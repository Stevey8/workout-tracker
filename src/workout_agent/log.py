"""Notes to a workout ready to save: a fixed pipeline with one model call.

read (model) -> convert (code) -> review table (code) -> the user types y -> save (database)
"""

from datetime import datetime
from zoneinfo import ZoneInfo

import anthropic

from .conventions import Conventions
from .convert import not_logged, review, to_workout
from .db import Database
from .parse import parse_notes


def conventions_for(db: Database) -> Conventions:
    """The user's conventions, with the time zone of their profile if they set one."""
    conventions = Conventions.load()
    zone = db.time_zone()
    return conventions.model_copy(update={"time_zone": zone}) if zone else conventions


def read_log(client: anthropic.Anthropic, db: Database, notes: str, today=None) -> tuple[dict, list[str]]:
    """The workout as it would be saved, and the questions that stand in the way."""
    conventions = conventions_for(db)
    today = today or datetime.now(ZoneInfo(conventions.time_zone)).date()
    library, load_types, routine, types = db.library(), db.load_types(), db.routine(), db.session_types()
    parsed = parse_notes(
        client, notes, library=library, routine_sessions=routine["sessions"], session_types=types,
        load_types=load_types, conventions=conventions, today=today, usual_session_types=db.usual_session_types(),
    )
    return to_workout(
        parsed, library=library, load_types=load_types, conventions=conventions, today=today,
        routine=routine, session_types=[t["slug"] for t in types],
    )


def workout_key(workout: dict) -> str:
    """The key a workout is saved under (its external_id): its day and session, such as 2026-12-14-leg."""
    session = workout.get("routine_session") or workout.get("type") or "full_body"
    return f"{workout['performed_at'][:10]}-{session}"


def next_key(key: str, logged: list[dict]) -> str:
    """The key for another workout of the same kind that day: the key, then key-2, key-3, ..."""
    numbers = [1 if w["external_id"] == key else int(w["external_id"][len(key) + 1:]) for w in logged]
    return f"{key}-{max(numbers) + 1}" if numbers else key


def prepare(
    client: anthropic.Anthropic, db: Database, notes: str, finished: bool = True, same_day: str | None = None
) -> dict:
    """The review table and the workout behind it, once the session is finished. Saves nothing.

    A session is finished when every exercise its routine session has is logged, or when the user says so.
    same_day: "another" for a further workout of the same kind that day, or the external_id of the
    workout to correct. Without it, a workout of the same kind already logged that day stops here.
    """
    workout, questions = read_log(client, db, notes)
    missing = not_logged(workout, db.routine())
    if questions:
        return {"status": "questions", "questions": questions, "not_logged": missing}
    if not finished and (missing or not workout.get("routine")):
        return {"status": "not finished, nothing saved yet", "not_logged": missing}

    key, overwrite, note = workout_key(workout), False, ""
    logged = db.same_day_workouts(key)
    if same_day is None and logged:
        return {"status": "a workout of this kind is already logged that day, nothing shown yet", "logged": logged,
                "next": "Unless the notes make it clear, ask the user: another workout, or a correction of which one. "
                        "Then call log_notes again with same_day."}
    if same_day == "another":
        external_id = next_key(key, logged)
        if external_id != key:
            note = f"Another workout that day, saved as {external_id}.\n\n"
    elif same_day:
        if not db.has_workout(same_day):
            return {"status": f"no workout is saved as {same_day}", "logged": logged}
        external_id, overwrite = same_day, True
        note = f"Replaces the workout saved as {same_day}.\n\n"
    else:
        external_id = key
    workout = {**workout, "external_id": external_id}
    names = {e["slug"]: e["name"] for e in db.library()}
    table = note + review(workout, names, missing, Conventions.load().equipment)
    return {"status": "ready", "workout": workout, "overwrite": overwrite, "table": table}


def confirm(question: str) -> bool:
    return input(f"{question} [y/N] ").strip().lower() in ("y", "yes")


def saved(result: dict) -> str:
    """What the database said, for the user."""
    if result.get("status") == "already_logged":
        return "Not saved: a workout was saved under the same key meanwhile. Log it again."
    return f"Saved ({result.get('status')}, {result.get('sets', 0)} sets, {result.get('session_type')} session)."
