# workout-tracker

A personal workout tracker. Monthly training plans are YAML documents in Git,
which is the source of truth, and every change is checked against a schema and
the exercise catalog. Logging completed workouts to Postgres is planned and not
part of the repo yet.

## Layout

```
plans/                   one YAML plan per month
exercises.yaml           exercise catalog, referenced by the plans
schema/                  JSON Schemas (Draft 2020-12) for both files
src/tracker/             validator and `tracker` command
tests/                   tests, with made-up fixtures (one per broken rule)
docs/QUESTIONS.md        open design questions
.github/workflows/       CI
```

`exercises.yaml` and `plans/2026-12.yaml` are placeholders for now.

## Setup

Needs Python 3.12 or newer.

```sh
python3.12 -m venv .venv
source .venv/bin/activate
pip install -e ".[dev]"
```

Keep the `-e`: the validator reads the schemas from this checkout.

## Validate a plan

```sh
tracker validate plans/2026-12.yaml
```

It exits 0 on success and 1 on failure, with a list of errors. Three stages run
in order, stopping at the first one that fails:

1. `yaml`: both files parse, with no duplicate keys
2. `schema`: both files match their schema
3. `references`: exercise ids are unique, every `exercise_id` and scheduled
   session exists, and `order` is unique within a session

Options: `--until yaml|schema|references` stops after a stage, and
`--exercises PATH` uses another catalog.

## Tests and linting

```sh
pytest
ruff check .
yamllint --strict plans exercises.yaml .github/workflows
```
