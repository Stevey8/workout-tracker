"""How well notes are read: real notes against the rows they should become.

    uv run --env-file .env python evals/run.py

Cases are JSON files in evals/cases (ignored by Git): notes, expected, and today
(optional, the day they were written). expected names its routine_session, or
its type if it followed no routine. Each run calls the API once per case.
"""

import json
from datetime import date
from pathlib import Path

import anthropic

from workout_agent.db import Database
from workout_agent.log import read_log


def rows(workout: dict) -> set:
    return {tuple(sorted((k, float(v) if isinstance(v, int) else v) for k, v in row.items())) for row in workout["sets"]}


def main() -> None:
    client, db = anthropic.Anthropic(), Database()
    cases = sorted(Path("evals/cases").glob("*.json"))
    passed = 0
    for path in cases:
        case = json.loads(path.read_text())
        want = case["expected"]
        got, questions = read_log(client, db, case["notes"], date.fromisoformat(case.get("today", want["performed_at"][:10])))
        missing, extra = rows(want) - rows(got), rows(got) - rows(want)
        session = lambda w: w.get("routine_session") or w.get("type")  # noqa: E731
        same_day = (got.get("performed_at") or "")[:10] == want["performed_at"][:10] and session(got) == session(want)
        ok = not (missing or extra or questions) and same_day
        passed += ok
        print(f"{'PASS' if ok else 'FAIL'} {path.stem}: {len(rows(want)) - len(missing)}/{len(rows(want))} rows")
        for label, items in (("missing", missing), ("extra", extra)):
            for row in sorted(items, key=str):
                print(f"     {label}: {dict(row)}")
        for question in questions:
            print(f"     asked: {question}")
        print(f"     notes: {got.get('notes')!r}, expected {want.get('notes')!r}")
    print(f"\n{passed} of {len(cases)} cases passed")


if __name__ == "__main__":
    main()
