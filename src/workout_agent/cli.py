"""workout log [FILE]   save one workout from notes (a file, or typed in)
workout chat         ask questions and log, in conversation"""

import sys
from pathlib import Path

import anthropic
import postgrest
import supabase_auth.errors

from .agent import Agent
from .db import Database
from .log import save_log
from .parse import ModelError


def log(client: anthropic.Anthropic, db: Database, args: list[str]) -> None:
    overwrite = "--overwrite" in args
    files = [a for a in args if a != "--overwrite"]
    if files:
        notes = Path(files[0]).read_text()
    else:
        print("Paste your notes, then Ctrl-D on an empty line:")
        notes = sys.stdin.read()
        sys.stdin = open("/dev/tty")  # stdin has ended, and the questions below need it
    while True:
        result = save_log(client, db, notes, overwrite)
        if result["status"] != "questions":
            break
        for question in result["questions"]:
            notes += f"\n{question} {input(f'{question} ')}"
    if result["status"] == "already_logged":
        print("Already logged for that day and session. Run again with --overwrite to replace it.")
    else:
        print(result)


def chat(client: anthropic.Anthropic, db: Database) -> None:
    agent = Agent(client, db)
    print("Ask about your training, or paste a workout on one line. Ctrl-D to leave.")
    while True:
        try:
            text = input("\n> ").strip()
        except EOFError:
            return
        if text:
            print(agent.ask(text))


def main() -> None:
    command, *args = sys.argv[1:] or ["help"]
    if command not in ("log", "chat"):
        raise SystemExit(__doc__)
    try:
        client, db = anthropic.Anthropic(), Database()
        log(client, db, args) if command == "log" else chat(client, db)
    except (ModelError, anthropic.APIError, anthropic.AnthropicError) as error:
        raise SystemExit(f"Claude: {error}") from None
    except (postgrest.APIError, supabase_auth.errors.AuthError) as error:
        raise SystemExit(f"Supabase: {error.message}") from None
