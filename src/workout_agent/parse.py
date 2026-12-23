"""The one step that needs a model: read free text into fields.

The model reports what was written and never does arithmetic. Everything after
this (totals, sides, defaults) is plain code in convert.py.
"""

import json
from datetime import date

import anthropic
from pydantic import BaseModel, Field

from .conventions import Conventions, Written

MODEL = "claude-opus-5-5"
# If a safety classifier declines a request, the API retries it on another model.
FALLBACK = {"betas": ["server-side-fallback-2026-07-01"], "fallbacks": "default"}


class Entry(BaseModel):
    """Sets of one exercise that were all the same."""

    written_name: str = Field(description="The exercise as written in the notes")
    exercise: str | None = Field(description="Its slug in the library, or null if none is clearly the same exercise")
    sets: int | None = Field(description="Number of sets, or null if not written")
    reps: int | None
    duration_s: float | None
    distance_m: float | None
    weight: float | None = Field(description="The number as written, with no conversion. Negative for assistance")
    weight_unknown: bool = Field(description="True only if the notes say the weight was forgotten or not recorded")
    equipment: str | None = Field(description="A load type, only if the notes say what was used, else null")
    weight_is: Written | None = Field(
        description="Only if the notes say so: per_side (per hand, or plates on each side) or total. Else null"
    )
    side: str | None = Field(description="left or right, only if these sets were done on that side alone. Else null")
    note: str | None = Field(description="Anything else said about this exercise, such as a goal, close to as written")


class ParsedLog(BaseModel):
    day: str | None = Field(description="YYYY-MM-DD, or null if the notes do not say")
    time: str | None = Field(description="HH:MM start time, 24 hours, or null")
    routine_session: str | None = Field(
        description="One of the routine's session names, if the notes follow that session. Else null"
    )
    session_type: str | None = Field(
        description="A session type slug: the routine session's type if there is one; else what the notes say, "
        "or else the type that best fits the exercises done. Null only if nothing fits"
    )
    note: str | None = Field(description="Anything said about the workout as a whole")
    entries: list[Entry]
    unclear: list[str] = Field(description="Questions for the user about things that could be read in two ways")


SYSTEM = """You read workout notes into fields. People write them in shorthand, each in their own way.

- Report what is written. Do not convert weights, multiply for two sides, or fill in defaults: later code does that from the user's conventions. Leave a field null when the notes do not say.
- "60x6" is weight x reps. "3x60x6" or "60x6x3" includes sets: use judgment, and put it in `unclear` if it can be read two ways.
- Sets that differ become separate entries, in order: "60x6, 60x6, 60x5" is an entry of 2 sets and one of 1 set. If the two sides differ, use separate entries with `side`.
- Match each exercise to the library by meaning, including abbreviations and the user's nicknames. Use the session and the rest of the notes to choose between similar ones. If nothing in the library is the same exercise, use null: a similar exercise is not the same one.
- The session: if the notes follow one of the routine's sessions (by name, or because the exercises are that session's), use its name in `routine_session` and its type in `session_type`. Otherwise leave `routine_session` null and pick `session_type` from `session_types`: what the notes say ("cardio day" is not a type: pick run, bike or swim if clear), else the type the exercises fit best, helped by `usual_session_types` (the type each exercise was usually logged under).
- A short name matches the exercise the context points to. If the routine session has only one squat, "squat" is that squat.
- Notes can speak for several exercises at once ("core day, 8 reps of everything, 16 if it alternates"). Write one entry for each exercise of that routine session, and use each one's laterality and log format from the library to tell which part applies. An exercise the notes treat on its own ("plank 1 min") follows that instead.
- An exercise with `is_composite` is a fixed sequence, described in the library. Its name alone is enough: leave reps null unless the notes say how many rounds. If the notes spell out its usual parts, that is still one entry. If a part was done differently, say so in the note.
- An approximate weight ("about 10") is that weight, with "about 10 lb" in the note. Never make up a weight.
- In a carry or a run, "30m" is meters unless the context says minutes. In a hold, "1min" is 60 seconds.
- A goal for next time ("progress to 60x7") is a note, not a set.
- If the notes correct themselves, use the correction.
- Ask in `unclear` only when the answer would change what is saved. Do not ask about missing dates, session types or equipment: later code does."""


class ModelError(Exception):
    """The model did not return a usable answer."""


def check(response) -> None:
    if response.stop_reason == "refusal":
        raise ModelError("the model declined to answer")
    if response.stop_reason == "max_tokens":
        raise ModelError("the answer was cut off")


def parse_notes(
    client: anthropic.Anthropic,
    notes: str,
    *,
    library: list[dict],
    routine_sessions: dict[str, dict],
    session_types: list[dict],
    load_types: list[str],
    conventions: Conventions,
    today: date,
    usual_session_types: dict[str, str] | None = None,
) -> ParsedLog:
    context = {
        "library": library,
        "routine_sessions": routine_sessions,
        "session_types": session_types,
        "usual_session_types": usual_session_types or {},
        "load_types": load_types,
        "nicknames": conventions.nicknames,
    }
    response = client.beta.messages.parse(
        model=MODEL,
        max_tokens=16000,
        output_config={"effort": "medium"},
        output_format=ParsedLog,
        system=f"{SYSTEM}\n\n{json.dumps(context, sort_keys=True)}",
        messages=[{"role": "user", "content": f"Today is {today:%A %Y-%m-%d}.\n\n<notes>\n{notes}\n</notes>"}],
        **FALLBACK,
    )
    check(response)
    if response.parsed_output is None:
        raise ModelError("the model returned no data")
    return response.parsed_output
