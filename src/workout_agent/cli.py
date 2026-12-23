"""workout log [FILE]   log one workout from notes (a file, or typed in)
workout chat         ask questions and log, in conversation

Either way, the workout is saved only when the user types y below its table."""

import sys
from pathlib import Path

import anthropic
import postgrest
import supabase_auth.errors

from .agent import Agent
from .db import Database
from .parse import ModelError


def converse(agent: Agent, text: str | None, until_saved: bool) -> None:
    while True:
        if text and text.lower() in ("y", "yes") and agent.pending:
            print(agent.save())
            if until_saved:
                return
        elif text:
            print(agent.ask(text))
        try:
            text = input("\n> ").strip()
        except EOFError:
            return


def log(agent: Agent, args: list[str]) -> None:
    files = [a for a in args if a != "--overwrite"]
    if files:
        notes = Path(files[0]).read_text()
    else:
        print("Paste your notes, then Ctrl-D on an empty line:")
        notes = sys.stdin.read()
        sys.stdin = open("/dev/tty")  # stdin has ended, and the questions below need it
    replace = " It replaces the workout already saved for that day and session." if "--overwrite" in args else ""
    converse(agent, f"Log this workout. These notes are the whole session.{replace}\n\n{notes}", until_saved=True)


def main() -> None:
    command, *args = sys.argv[1:] or ["help"]
    if command not in ("log", "chat"):
        raise SystemExit(__doc__)
    try:
        agent = Agent(anthropic.Anthropic(), Database())
        if command == "log":
            log(agent, args)
        else:
            print("Ask about your training, or log a workout. Ctrl-D to leave.")
            converse(agent, None, until_saved=False)
    except (ModelError, anthropic.APIError, anthropic.AnthropicError) as error:
        raise SystemExit(f"Claude: {error}") from None
    except (postgrest.APIError, supabase_auth.errors.AuthError) as error:
        raise SystemExit(f"Supabase: {error.message}") from None
