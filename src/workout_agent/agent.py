"""The agent: the model chooses which tools to call, in a loop, until it can answer.

The model cannot save a workout. log_notes holds it, and only the user's own "y",
handled by code, saves it. Rules are confirmed inside the remember tool.
"""

import json
from datetime import datetime
from typing import Literal
from zoneinfo import ZoneInfo

import anthropic
from anthropic import beta_tool

from .conventions import Conventions
from .db import Database
from .log import confirm, conventions_for, prepare, saved
from .parse import FALLBACK, MODEL, check

SYSTEM = """You help one person log their workouts and make sense of them.

- To log, pass the notes to log_notes as the user wrote them, adding any answers they gave. It converts weights by the user's conventions, so do not convert anything yourself.
- Users may log a session bit by bit. Nothing is kept between calls, so pass log_notes everything they wrote about this session so far. It says what the routine session still has; mention that in a few words.
- Every workout has a session type. If the user names none, log_notes picks one from the exercises, and full_body when nothing fits. The table shows it: mention it if it looks like a guess.
- Once the session is finished, log_notes shows the user a table of what will be saved and returns it to you. The table is what gets saved: never contradict it or describe the workout differently. Do not repeat it. Add a short remark, only on what is worth a second look: a row that does not match the notes, anything vague, equipment marked "usually", a skipped exercise. If you see a habit worth keeping, offer to remember it so they are not asked again. If nothing stands out, say so in a few words. Then ask them to type y to save, or to say what to change.
- You cannot save. Only the user's y does that. If they want a change, call log_notes again with the corrected notes.
- If log_notes says a workout of this kind is already logged that day, decide only when the notes make it clear: they say second, another or evening, or give a start time different from the logged ones. Then call log_notes again with same_day "another". Otherwise ask the user whether this is another workout or a correction, and if there are several, which one (name them by start time and exercises).
- To correct a workout already saved, pass its external_id as same_day. get_history gives it.
- If log_notes returns questions, ask the user. Do not answer them yourself.
- Take facts about past workouts from get_history, never from memory. Weights there are total pounds; sets of a per_side exercise have one row per side.
- The library has starter exercises, shared by everyone, and the user's own. A short name ("squat") means the exercise the context points to: the one in the routine session, else the one they log most.
- When you suggest what to do next, base it on the logged sets and notes, and say which workout it comes from. If there is little history, say so.
- When the user states a lasting habit ("I always write plates per side"), or you see the same pattern several times, offer it to `remember`. A one-day exception is not a habit.
- A user may follow several routines at once. get_schedule shows, for each, its sessions and its plan for the period around a day, with the workouts done in it. Work out what is left from the plan and what was done, and say it in a few words. The plan is the user's own: when they ask, compare by their plan's shape (days, a cycle, counts), not yours.
- To plan a period, call save_schedule. The plan is JSON of any shape that fits how the user plans: weekdays, numbered days, counts, anything. Name each session as {"session": "<name>"} with the routine's exact session name; other keys, such as "time", are free. For a new period, start from their previous plan and change only what they ask. ends_on is the last day: 6 days after the start for a week, n - 1 for an n-day cycle, or the day they give. Saving the same starts_on again replaces that period. The user confirms each save.
- Be brief. This is a terminal: no tables or headings."""


def build_tools(client: anthropic.Anthropic, db: Database, pending: dict) -> list:
    def today() -> str:
        return datetime.now(ZoneInfo(conventions_for(db).time_zone)).date().isoformat()

    @beta_tool
    def get_routine() -> str:
        """The routine in use (each session's type and exercises, in the order last done, then any not done yet), the session types and the exercise library."""
        return json.dumps({"routine": db.routine(), "session_types": db.session_types(), "library": db.library()})

    @beta_tool
    def get_history(exercise: str | None = None, session: str | None = None, workouts: int = 3) -> str:
        """The latest workouts, newest first, with their notes and sets.

        Args:
            exercise: Only this exercise, by slug.
            session: Only this session: a routine session name or a session type slug.
            workouts: How many workouts to return.
        """
        found = db.history(exercise, session, workouts)
        return json.dumps(found) if found else "Nothing logged that matches."

    @beta_tool
    def log_notes(notes: str, finished: bool = False, same_day: str | None = None) -> str:
        """Read workout notes. Once the session is finished, show the user a table of what would be saved.

        Args:
            notes: All the user's notes on this session, as written, plus any answers they gave to earlier questions.
            finished: True only when the user says the session is done, or when correcting a saved workout. Not needed once every exercise of the routine session is logged.
            same_day: "another" when this is a further workout of the same kind that day, or the external_id of a saved workout to correct (only when the user asks to correct it).
        """
        pending.clear()
        result = prepare(client, db, notes, finished, same_day)
        if result["status"] == "ready":
            pending.update(workout=result.pop("workout"), overwrite=result.pop("overwrite"))
            print(f"\n{result['table']}\n")
            result["status"] = "shown to the user, waiting for them to type y"
        return json.dumps(result)

    @beta_tool
    def get_schedule(day: str | None = None) -> str:
        """Each routine's sessions and its schedule for the period around a day, with the workouts done in that period.
        If no period covers the day, the routine's previous schedule instead.

        Args:
            day: The day, as YYYY-MM-DD. Today if not given.
        """
        return json.dumps(db.schedules(day or today()))

    @beta_tool
    def save_schedule(routine: str, starts_on: str, ends_on: str, plan: dict, notes: str | None = None) -> str:
        """Save a routine's plan for one period, if the user confirms. Replaces the period starting on the same day.

        Args:
            routine: The routine's slug.
            starts_on: The first day, as YYYY-MM-DD.
            ends_on: The last day, as YYYY-MM-DD.
            plan: The plan, any shape. Each session as {"session": "<exact session name>"}.
            notes: Anything about this period, such as a trip.
        """
        print(f"\n{routine}, {starts_on} to {ends_on}:\n{json.dumps(plan, indent=1)}" + (f"\n{notes}" if notes else "") + "\n")
        if not confirm(f"Save this schedule for {routine}?"):
            return "Declined by the user."
        db.save_schedule(routine, starts_on, ends_on, plan, notes)
        return "Saved."

    @beta_tool
    def remember(
        kind: Literal["nickname", "equipment", "weight_written_as", "bar_lb", "default_sets"], name: str, value: str
    ) -> str:
        """Save a lasting rule about how this user writes their logs, if they confirm.

        Args:
            kind: nickname (name: their word, value: exercise slug), equipment (name: exercise slug, value: load type), weight_written_as (name: load type, value: per_side or total), bar_lb (name: load type, value: pounds), default_sets (name: empty, value: a number).
            name: What the rule is about.
            value: The rule.
        """
        rules = Conventions.load().model_dump()
        slugs, load_types = {e["slug"] for e in db.library()}, set(db.load_types())
        exercise = {"nickname": value, "equipment": name}.get(kind)
        load_type = {"equipment": value, "weight_written_as": name, "bar_lb": name}.get(kind)
        if exercise is not None and exercise not in slugs:
            return f"Not saved: {exercise} is not an exercise slug."
        if load_type is not None and load_type not in load_types:
            return f"Not saved: {load_type} is not a load type. Use one of {sorted(load_types)}."
        if kind == "default_sets":
            rules[kind] = value
        else:
            rules["nicknames" if kind == "nickname" else kind][name] = value
        updated = Conventions.model_validate(rules)
        if not confirm(f"Remember {kind}: {f'{name} = ' if name else ''}{value}?"):
            return "Declined by the user."
        updated.save()
        return "Saved."

    return [get_routine, get_history, log_notes, get_schedule, save_schedule, remember]


def run_tool(tools: dict, call) -> dict:
    result = {"type": "tool_result", "tool_use_id": call.id}
    try:
        return {**result, "content": tools[call.name].call(call.input)}
    except Exception as error:  # the model sees the error and can correct itself
        return {**result, "content": f"{type(error).__name__}: {error}", "is_error": True}


class Agent:
    def __init__(self, client: anthropic.Anthropic, db: Database) -> None:
        self.client = client
        self.db = db
        self.pending: dict = {}  # a workout shown to the user, not saved yet
        self.news: str | None = None  # what happened since the model last spoke
        self.tools = build_tools(client, db, self.pending)
        today = datetime.now(ZoneInfo(conventions_for(db).time_zone))
        self.system = f"{SYSTEM}\n\nToday is {today:%A %Y-%m-%d}."
        self.messages: list = []

    def save(self) -> str:
        """Save the workout on the table. Called by code when the user types y, never by the model."""
        result = saved(self.db.log_workout(self.pending["workout"], self.pending["overwrite"]))
        self.pending.clear()
        self.news = f"(The user typed y. {result})"
        return result

    def ask(self, text: str, max_turns: int = 12) -> str:
        """One question, with as many tool calls as it takes."""
        if self.news:
            text, self.news = f"{self.news}\n\n{text}", None
        self.messages.append({"role": "user", "content": text})
        by_name = {tool.name: tool for tool in self.tools}
        for _ in range(max_turns):
            response = self.client.beta.messages.create(
                model=MODEL,
                max_tokens=16000,
                output_config={"effort": "medium"},
                cache_control={"type": "ephemeral"},
                system=self.system,
                tools=self.tools,
                messages=self.messages,
                **FALLBACK,
            )
            check(response)
            self.messages.append({"role": "assistant", "content": response.content})
            calls = [block for block in response.content if block.type == "tool_use"]
            if not calls:
                return "".join(block.text for block in response.content if block.type == "text")
            for call in calls:
                print(f"  · {call.name} {json.dumps(call.input)[:100]}")
            self.messages.append({"role": "user", "content": [run_tool(by_name, call) for call in calls]})
        return "I stopped after too many steps. Try a narrower question."
