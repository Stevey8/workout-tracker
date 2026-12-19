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
}  # a routine needs nothing: naming it means one round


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
    plan: dict | None = None,
) -> tuple[dict, list[str]]:
    """The argument of log_workout, and what must be answered before it can be saved."""
    exercises = {e["slug"]: e for e in library}
    questions = list(log.unclear)
    notes = [log.note] if log.note else []
    rows: list[dict] = []
    done: dict[tuple, int] = defaultdict(int)  # sets so far, by exercise and side

    performed_at = plan_slug = None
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
            # Earlier workouts are saved without a plan: they did not follow this one.
            if plan and plan["started_on"] and str(day) >= plan["started_on"] and log.session in plan["sessions"]:
                plan_slug = plan["slug"]
            performed_at = datetime.combine(day, start, ZoneInfo(conventions.time_zone)).isoformat()
    if log.session is None:
        questions.append("Which session was this?")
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
        measures, ask = NEEDS.get(exercise["log_format"], ((), ""))
        if measures and all(getattr(entry, m) is None for m in measures):
            questions.append(ask.format(slug))
        routine = exercise["log_format"] == "routine"
        reps = entry.reps or (1 if routine else None)
        sets = entry.sets or (1 if routine else conventions.default_sets)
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

    workout = {"performed_at": performed_at, "session": log.session, "plan": plan_slug, "notes": "; ".join(notes) or None, "sets": rows}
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


def describe(workout: dict) -> str:
    """The workout as it will be saved, one line per exercise and kind of set."""
    groups: dict[tuple, dict[int, set]] = {}
    for row in workout["sets"]:
        key = (row["exercise"], row.get("reps"), row.get("duration_s"), row.get("distance_m"),
               row.get("load_lb"), row.get("load_type"))
        groups.setdefault(key, {}).setdefault(row["set"], set()).add(row.get("side"))
    lines = [f"{workout.get('session')}, {workout.get('performed_at')}, {workout.get('plan') or 'no'} plan"]
    for (slug, reps, seconds, meters, load, load_type), sets in groups.items():
        what = [f"{v:g} {unit}" for v, unit in ((reps, "reps"), (seconds, "s"), (meters, "m")) if v is not None]
        sides = {side for group in sets.values() for side in group}
        each = " each side" if {"left", "right"} <= sides else "".join(f" {s} only" for s in sides if s)
        weight = f" @ {load:g} lb total" if load is not None else " @ weight not recorded" if load_type else ""
        lines.append(f"  {slug:<32} {len(sets)} x {', '.join(what)}{each}{weight}{f' ({load_type})' if load_type else ''}")
    if workout.get("notes"):
        lines.append(f"  notes: {workout['notes']}")
    return "\n".join(lines)
