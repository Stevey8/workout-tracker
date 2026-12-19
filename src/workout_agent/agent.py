"""The agent: the model chooses which tools to call, in a loop, until it can answer.

Anything that changes data asks the user inside the tool, so the model cannot skip it.
"""

import json
from datetime import datetime
from typing import Literal
from zoneinfo import ZoneInfo

import anthropic
from anthropic import beta_tool

from .conventions import Conventions
from .db import Database
from .log import confirm, save_log
from .parse import FALLBACK, MODEL, check

SYSTEM = """You help one person log their workouts and make sense of them.

- To log, pass the notes to log_notes as the user wrote them, adding any answers they gave. It converts weights by the user's conventions and asks them to confirm, so do not convert anything yourself or ask for confirmation first.
- If log_notes returns questions, ask the user. Do not answer them yourself.
- Take facts about past workouts from get_history, never from memory. Weights there are total pounds; sets of a per_side exercise have one row per side.
- When you suggest what to do next, base it on the logged sets and notes, and say which workout it comes from. If there is little history, say so.
- When the user states a lasting habit ("I always write plates per side"), or you see the same pattern several times, offer it to `remember`. A one-day exception is not a habit.
- Be brief. This is a terminal: no tables or headings."""


def build_tools(client: anthropic.Anthropic, db: Database) -> list:
    @beta_tool
    def get_plan() -> str:
        """The current plan (exercises of each session, in order) and the exercise library."""
        return json.dumps({"plan": db.plan(), "library": db.library()})

    @beta_tool
    def get_history(exercise: str | None = None, session: str | None = None, workouts: int = 3) -> str:
        """The latest workouts, newest first, with their notes and sets.

        Args:
            exercise: Only this exercise, by slug.
            session: Only this session, by key.
            workouts: How many workouts to return.
        """
        found = db.history(exercise, session, workouts)
        return json.dumps(found) if found else "Nothing logged that matches."

    @beta_tool
    def log_notes(notes: str, overwrite: bool = False) -> str:
        """Read workout notes, show the user the result, and save it if they confirm.

        Args:
            notes: The user's notes, as written, plus any answers they gave to earlier questions.
            overwrite: Replace the workout already saved for that day and session. Only when the user asks to correct it.
        """
        return json.dumps(save_log(client, db, notes, overwrite))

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

    return [get_plan, get_history, log_notes, remember]


def run_tool(tools: dict, call) -> dict:
    result = {"type": "tool_result", "tool_use_id": call.id}
    try:
        return {**result, "content": tools[call.name].call(call.input)}
    except Exception as error:  # the model sees the error and can correct itself
        return {**result, "content": f"{type(error).__name__}: {error}", "is_error": True}


class Agent:
    def __init__(self, client: anthropic.Anthropic, db: Database) -> None:
        self.client = client
        self.tools = build_tools(client, db)
        today = datetime.now(ZoneInfo(Conventions.load().time_zone))
        self.system = f"{SYSTEM}\n\nToday is {today:%A %Y-%m-%d}."
        self.messages: list = []

    def ask(self, text: str, max_turns: int = 12) -> str:
        """One question, with as many tool calls as it takes."""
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
