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


def prepare(client: anthropic.Anthropic, db: Database, notes: str, finished: bool = True) -> dict:
    """The review table and the workout behind it, once the session is finished. Saves nothing.

    A session is finished when every exercise its routine session has is logged, or when the user says so.
    """
    workout, questions = read_log(client, db, notes)
    missing = not_logged(workout, db.routine())
    if questions:
        return {"status": "questions", "questions": questions, "not_logged": missing}
    if not finished and (missing or not workout.get("routine")):
        return {"status": "not finished, nothing saved yet", "not_logged": missing}
    names = {e["slug"]: e["name"] for e in db.library()}
    return {"status": "ready", "workout": workout, "table": review(workout, names, missing, Conventions.load().equipment)}


def confirm(question: str) -> bool:
    return input(f"{question} [y/N] ").strip().lower() in ("y", "yes")


def saved(result: dict) -> str:
    """What the database said, for the user."""
    if result.get("status") == "already_logged":
        return "Not saved: a workout is already logged for that day and session. Ask to replace it."
    return f"Saved ({result.get('status')}, {result.get('sets', 0)} sets, {result.get('session_type')} session)."
