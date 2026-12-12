# workout-tracker

A personal workout tracker. Monthly training plans are YAML documents in Git,
which is the source of truth, and every change is checked against a schema and
the exercise catalog. Postgres holds a loaded copy of both, next to the log of
completed workouts. There is no command for logging workouts yet.

## Layout

```
plans/                   one YAML plan per month
exercises.yaml           exercise catalog, referenced by the plans
schema/                  JSON Schemas (Draft 2020-12) for both files
sql/migrations/          numbered migrations, each applied once
sql/views/               views, recreated by every migrate
src/tracker/             validator, database code and `tracker` command
tests/                   tests, with made-up fixtures (one per broken rule)
docs/QUESTIONS.md        design questions, open and resolved
TODO.md                  left out of v1
docker-compose.yml       local Postgres 16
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

Keep the `-e`: the schemas and SQL are read from this checkout.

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

The `references` stage also checks that `min` is not above `max` in a rep range,
and that `distance` is only used with cardio exercises.

## Database

Needs Postgres 15 or newer, and is tested on 16. For a local one, with Docker:

```sh
cp .env.example .env
docker compose up -d --wait
tracker db migrate
tracker load exercises
tracker load plan plans/2026-12.yaml
```

| Variable | Used by | Meaning |
| --- | --- | --- |
| `DATABASE_URL` | `tracker` | Database to use. The environment wins over `.env`. |
| `TEST_DATABASE_URL` | `pytest` | Server for tests. Default: the Docker one. |

Never commit `.env`.

- `tracker db migrate` applies pending migrations and recreates the views, in one
  transaction. Running it again is safe. Do not edit a migration that has been
  applied, add a new one.
- `tracker load exercises` upserts the catalog. Exercises missing from the YAML
  become inactive and are never deleted.
- `tracker load plan FILE` upserts the plan with the current commit. It warns if
  the file has uncommitted changes.

Both load commands validate first and load nothing if that fails.

### Logged sets

The catalog only describes exercises. The implement and load basis are in the
plan rx and on each set, and the views never fill them in. Whatever writes a set
must copy missing ones from that day's plan rx. If the plan has none either, it
leaves them null and reports it. Nothing in the repo writes sets yet.

With `unit` `bw`, `load` is an offset from bodyweight: 25 is weighted, -30 is
assisted, null or 0 is plain bodyweight.

| View | Rows |
| --- | --- |
| `v_sets` | Each set with `load_lb` and `total_load_lb`. |
| `v_last_performed` | Sets from the last time each exercise was done, per implement. |
| `v_progress` | Top load, reps and volume per exercise, implement and date. |

`total_load_lb` depends on the load basis:

- `per_side`: 2 × load + base weight of the implement, null if that is unknown
- `per_hand`: 2 × load, or 1 × load if the set has side left or right or the
  exercise is unilateral
- `total`: the load

It is null for `bw` loads and for sets without a load basis.

All tables have row level security without policies, so only their owner can read
them. This keeps them out of Supabase's public API. A different database role
would see no rows until you add a policy for it.

## Tests and linting

```sh
pytest                 # everything
pytest -m "not db"     # without a database
ruff check .
yamllint --strict plans exercises.yaml .github/workflows docker-compose.yml
```

Database tests create and drop their own databases on the test server, and never
use `DATABASE_URL`. They are skipped if the local server is not running.
