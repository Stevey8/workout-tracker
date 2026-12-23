"""From what was written to what is stored. No model here, so every rule is testable."""

from collections import defaultdict
from datetime import date, datetime, time
from zoneinfo import ZoneInfo

from .conventions import Conventions
from .parse import Entry, ParsedLog

BARS = {"barbell", "ez_bar", "trap_bar"}
# What a set must have, by log format, and how to ask for it. The database checks the same.
NEEDS = {
    "weight_reps": (("reps",), "How many reps of {}?"),
    "bodyweight_reps": (("reps",), "How many reps of {}?"),
    "hold": (("duration_s",), "How long did you hold {}?"),
    "carry": (("duration_s", "distance_m"), "How far or how long was {}?"),
    "cardio": (("duration_s", "distance_m"), "How far or how long was {}?"),
}  # a composite needs nothing: naming it means one round


def total_lb(weight: float, load_type: str, conventions: Conventions, weight_is: str | None = None) -> float:
    """Total load. weight_is, from the notes, beats the user's usual way of writing."""
    written_as = weight_is or conventions.weight_written_as.get(load_type, "total")
    if written_as == "total":
        return weight
    if load_type in BARS and load_type not in conventions.bar_lb:
        raise ValueError(f"How much does your {load_type} weigh?")
    return 2 * weight + conventions.bar_lb.get(load_type, 0)


def to_workout(
    log: ParsedLog, *, library: list[dict], load_types: list[str], conventions: Conventions, today: date,
    routine: dict | None = None, session_types: list[str] | None = None,
) -> tuple[dict, list[str]]:
    """The argument of log_workout, and what must be answered before it can be saved.

    The workout follows the routine only if the notes name one of its sessions: nothing links by date,
    and the link can be changed later. Without a session type, the database types it full_body.
    """
    exercises = {e["slug"]: e for e in library}
    questions = list(log.unclear)
    notes = [log.note] if log.note else []
    rows: list[dict] = []
    done: dict[tuple, int] = defaultdict(int)  # sets so far, by exercise and side

    performed_at = None
    if log.day is None:
        questions.append("What date was this workout?")
    else:
        try:
            day = date.fromisoformat(log.day)
            start = time.fromisoformat(log.time) if log.time else time(12)
        except ValueError:
            questions.append(f"What date and time was this workout? I read {log.day} {log.time or ''}".strip())
        else:
            if day > today:
                questions.append(f"{day} is in the future. What date was this workout?")
            performed_at = datetime.combine(day, start, ZoneInfo(conventions.time_zone)).isoformat()
    session: dict = {}
    if routine and log.routine_session in routine.get("sessions", {}):
        session = {"routine": routine["slug"], "routine_session": log.routine_session}  # its type comes with it
    elif log.session_type:
        if session_types is not None and log.session_type not in session_types:
            questions.append(f'"{log.session_type}" is not one of your session types. Which one was this workout?')
        session = {"type": log.session_type}
    if not log.entries:
        questions.append("I found no sets in these notes. What did you do?")

    for entry in log.entries:
        exercise = exercises.get(entry.exercise or "")
        if exercise is None:
            questions.append(f'"{entry.written_name}" is not in your library. Which exercise is it?')
            continue
        slug = exercise["slug"]
        if entry.note:
            notes.append(f"{slug}: {entry.note}")
        load, question = _load(entry, exercise, load_types, conventions)
        if question:
            questions.append(question)
        composite = exercise.get("is_composite", False)
        measures, ask = NEEDS.get(exercise["log_format"], ((), ""))
        if measures and not composite and all(getattr(entry, m) is None for m in measures):
            questions.append(ask.format(slug))
        reps = entry.reps or (1 if composite else None)
        sets = entry.sets or (1 if composite else conventions.default_sets)
        if sets is None:
            questions.append(f"How many sets of {slug}?")
            continue

        if exercise["laterality"] != "per_side":
            sides = [None]
        else:
            sides = [entry.side] if entry.side else ["left", "right"]
        first = {side: done[slug, side] for side in sides}
        for i in range(1, sets + 1):
            for side in sides:
                row = {
                    "exercise": slug, "set": first[side] + i, "side": side, "reps": reps,
                    "duration_s": entry.duration_s, "distance_m": entry.distance_m, **load,
                }
                rows.append({k: v for k, v in row.items() if v is not None})
                done[slug, side] = first[side] + i

    workout = {"performed_at": performed_at, **session, "notes": "; ".join(notes) or None, "sets": rows}
    return {k: v for k, v in workout.items() if v is not None}, questions


def _load(entry: Entry, exercise: dict, load_types: list[str], conventions: Conventions) -> tuple[dict, str | None]:
    slug = exercise["slug"]
    load_type = entry.equipment or conventions.equipment.get(slug)
    if entry.weight is None:
        if entry.weight_unknown or load_type == "band":  # saved as loaded, weight blank
            if load_type in load_types:
                return {"load_type": load_type}, None
            return {}, f"What equipment did you use for {slug}?"
        if exercise["log_format"] in ("weight_reps", "carry"):
            return {}, f"What weight did you use for {slug}? (It is fine if you do not remember.)"
        return {}, None
    if load_type not in load_types:
        return {}, f"What equipment did you use for {slug} ({entry.weight:g})?"
    try:
        return {"load_lb": total_lb(entry.weight, load_type, conventions, entry.weight_is), "load_type": load_type}, None
    except ValueError as error:
        return {}, str(error)


def not_logged(workout: dict, routine: dict) -> list[str]:
    """Exercises the routine session has that are not in the workout."""
    session = routine["sessions"].get(workout.get("routine_session"), {}) if workout.get("routine") else {}
    planned = session.get("exercises", [])
    done = {row["exercise"] for row in workout["sets"]}
    return [slug for slug in planned if slug not in done]


def review(workout: dict, names: dict[str, str], missing: list[str] = (), usual: dict[str, str] = {}) -> str:
    """The workout as it will be saved, for the user to check: a table with one row per exercise.

    usual: the load type each exercise is normally done with. Anything else is pointed out.
    """
    by_exercise: dict[str, dict] = {}
    for row in workout["sets"]:
        by_exercise.setdefault(row["exercise"], {}).setdefault(row.get("side"), []).append(row)
    table = [("Exercise", "Sets", "Reps", "Total weight", "Equipment")]
    for slug, sides in by_exercise.items():
        cells = {side: _cells(rows, usual.get(slug)) for side, rows in sides.items()}
        if {"left", "right"} == set(cells) and cells["left"] == cells["right"]:
            cells = {"each side": cells["left"]}
        for side, values in cells.items():  # sides that differ get a row each
            table.append((names.get(slug, slug) + (f" ({side})" if side else ""), *values))
    widths = [max(len(row[i]) for row in table) for i in range(len(table[0]))]
    table.insert(1, tuple("-" * width for width in widths))
    lines = ["  ".join(cell.ljust(width) for cell, width in zip(row, widths)).rstrip() for row in table]
    session = workout.get("routine_session") or workout.get("type") or "full_body"
    routine = f"routine {workout['routine']}" if workout.get("routine") else "no routine"
    lines = [f"{session}, {workout.get('performed_at', '')[:10]}, {routine}", "", *lines]
    if workout.get("notes"):
        lines += ["", f"Notes: {workout['notes']}"]
    if missing:
        lines += ["", f"In the routine, not logged: {', '.join(names.get(slug, slug) for slug in missing)}"]
    return "\n".join(lines)


def _cells(rows: list[dict], usual: str | None = None) -> tuple[str, str, str, str]:
    """Sets, reps (or time, distance), weight and equipment. A value that changes is listed set by set."""
    def each(texts: list[str]) -> str:
        return texts[0] if len(set(texts)) == 1 else ", ".join(texts)

    units = (("reps", ""), ("duration_s", " s"), ("distance_m", " m"))
    done = [" / ".join(f"{row[key]:g}{unit}" for key, unit in units if row.get(key) is not None) for row in rows]
    weight = [f"{row['load_lb']:g} lb" if "load_lb" in row else "not recorded" if "load_type" in row else "-" for row in rows]
    equipment = [_equipment(row.get("load_type"), usual) for row in rows]
    return str(len(rows)), each(done), each(weight), each(equipment)


def _equipment(load_type: str | None, usual: str | None) -> str:
    if load_type is None:
        return "-"
    text = load_type.replace("_", " ")
    return f"{text} (usually {usual.replace('_', ' ')})" if usual and load_type != usual else text
