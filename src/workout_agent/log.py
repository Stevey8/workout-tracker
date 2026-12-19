"""Notes to a saved workout: a fixed pipeline with one model call.

read (model) -> convert (code) -> the user confirms -> save (database)
"""

from datetime import datetime
from zoneinfo import ZoneInfo

import anthropic

from .conventions import Conventions
from .convert import describe, to_workout
from .db import Database
from .parse import parse_notes


def read_log(client: anthropic.Anthropic, db: Database, notes: str, today=None) -> tuple[dict, list[str]]:
    """The workout as it would be saved, and the questions that stand in the way."""
    conventions = Conventions.load()
    today = today or datetime.now(ZoneInfo(conventions.time_zone)).date()
    library, load_types, plan = db.library(), db.load_types(), db.plan()
    parsed = parse_notes(
        client, notes, library=library, sessions=plan["sessions"], load_types=load_types, conventions=conventions, today=today
    )
    return to_workout(
        parsed, library=library, load_types=load_types, conventions=conventions, today=today, plan=plan
    )


def confirm(question: str) -> bool:
    return input(f"{question} [y/N] ").strip().lower() in ("y", "yes")


def save_log(client: anthropic.Anthropic, db: Database, notes: str, overwrite: bool = False) -> dict:
    """Never saves without the user seeing exactly what will be stored."""
    workout, questions = read_log(client, db, notes)
    if questions:
        return {"status": "questions", "questions": questions}
    print(f"\n{describe(workout)}\n")
    if not confirm("Replace the workout saved for this day and session?" if overwrite else "Save this?"):
        return {"status": "declined by the user"}
    return db.log_workout(workout, overwrite)
