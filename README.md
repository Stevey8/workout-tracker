# workout-tracker

A workout tracker backend on Supabase: Postgres, Auth and row level security.
The database holds each user's exercise library, training plan and its history,
and the log of every workout. A small Python agent on top logs
workouts from plain notes and answers questions about them. There is no app yet:
the rest is tables, views and functions, reachable from the Supabase API as a signed-in user, or
with full access as the project owner.

## Layout

```
supabase/migrations/     the schema, as versioned migrations
supabase/tests/          pgTAP tests
supabase/examples/       example user, library, plan and workout files to load and copy
supabase/scripts/        my own library, plan and workout files (ignored by Git)
supabase/config.jsonc    local Supabase settings
src/workout_agent/       the Python agent: log from notes, ask questions
tests/                   its tests, no network
evals/                   how well it reads real notes (the notes are ignored by Git)
conventions.example.json how one user writes their logs
docs/schemas/            JSON Schema of a plan version body
docs/TODO.md             next steps and later ideas
```

## Architecture

```
exercise library  ->  plan        ->  workout  ->  post-workout log
(+ log formats,       (versions)                    (sets)
   relations)
```

### Layers

| Layer | Tables | Holds |
| --- | --- | --- |
| Library | `ref_log_formats`, `exercises`, `exercise_relations` | What exercises exist and what a set of each records. Edited in place. |
| Plan | `plans`, `plan_versions` | Session templates: which exercises each session can include. No sets, reps or loads. |
| Workout | `workouts` | One workout, stamped with the plan version it came from. |
| Log | `sets` | One row per set actually performed, or per side of it for a `per_side` exercise. |

Every table above except `ref_log_formats` belongs to a user; the `ref_` tables
are shared.

### Data model

A snowflake schema: `sets` is the fact table, one row per set performed. Its
dimensions are the workout (normalized out to the plan version and plan), the
exercise (out to its log format and laterality) and the load type.
`exercise_relations` is a bridge table between exercises, and `session_key` on
`workouts` is a degenerate dimension. The `ref_` tables are the outer, shared
dimensions; everything else is per user.

### Users and ownership

Users are Supabase Auth users (`auth.users`). There is no users table of our own.

- **Every user-owned row has `owner_id`,** which defaults to the signed-in user
  (`auth.uid()`). Slugs are unique per user, so two users can both have a `squat`.
- **Row level security** gives a signed-in user only their own rows, in every
  table and view, for reading and writing. Rows for someone else are refused.
- **Composite foreign keys** (`id, owner_id`) keep rows from mixing users: a set
  can only use its owner's workout and exercise, a workout its owner's plan
  version, a relation its owner's exercises. RLS alone would not stop this,
  because foreign key checks ignore RLS. These hold even for the project owner.
- **Deleting a user deletes all of their rows,** plan versions included.
- **The `ref_` tables are shared:** signed-in users can read them, and only the
  project owner can change them.

### Access

| Who | Connects with | Sees |
| --- | --- | --- |
| Project owner | Dashboard, SQL editor, `npx supabase … --remote`, service role key | Everything. RLS does not apply. |
| Signed-in user, or an app or agent acting for them | Supabase API with the anon key plus the user's access token | Their own rows only |
| Anyone else | Supabase API with the anon key alone | Nothing: `anon` has no table access at all |

On top of RLS, least privilege: `anon` has no grants, signed-in users cannot
write the `ref_` tables or truncate (which RLS does not cover), and the only
function they can call is `commit_plan_version` (plus `check_metric`, which the
set check runs as them). The service role key bypasses
everything, so it never goes into a frontend or a repo.

### Lookup lists

Tables starting with `ref_` hold reference data, so they sit together in the
Table Editor. Each is keyed by its value as text (`id`), so a row that uses one
stores the readable value itself. Four of them hold allowed values as rows, each
with a description:

| Table | Values of | Rows |
| --- | --- | --- |
| `ref_load_types` | `sets.load_type` | `barbell`, `dumbbell_pair`, `machine`, `band`, … (13) |
| `ref_laterality_types` | `exercises.laterality` | `bilateral`, `per_side`, `alternate_side` |
| `ref_relation_types` | `exercise_relations.relation_type` | `progression`, `modification`, `alternative` |
| `ref_workout_sources` | `workouts.source` | `manual`, `apple_health` |

The project owner adds, renames or deletes a row to change them, with no
migration. A rename updates the rows that use it; a value in use cannot be
deleted. The fifth,
`ref_log_formats`, works the same way and is described below; its `id` is the
value of `exercises.log_format`.

`metric_mode` (`required`, `optional`, `none`) stays an enum: the validation is
written in exactly these three values, so a new one would need new code anyway.

### Log formats

A log format says what a set of an exercise records. Two rules:

1. A set has at least one of the format's `measures`, and no others.
2. `load` is `required`, `optional` or `none`. Required means the equipment
   (`load_type`) is named. The weight may always be unknown.

| Format | measures | load |
| --- | --- | --- |
| `weight_reps` | reps | required |
| `bodyweight_reps` | reps | optional |
| `carry` | duration, distance | required |
| `hold` | duration | optional |
| `cardio` | duration, distance | none |
| `routine` | reps | optional |

These rows are reference data in the migrations. A new format is a new row, with
no code change.

A `routine` is a fixed sequence logged as one thing: its reps are rounds, and its
parts are in the exercise's `description`.

### Laterality

Each exercise has a `laterality`:

- `bilateral`: both sides work together, as in a squat or bench press.
- `per_side`: each side is worked on its own. Two target sets mean two per side,
  logged as four rows: sets 1 and 2, each with `side` `left` and `right`.
- `alternate_side`: sides alternate within a set, and reps are the total. Twelve
  reps are six per side.

`sets.side` is required for `per_side` and null for the others. That rule is
`side_mode` in `ref_laterality_types`, checked by the same trigger as the metrics.

### Exercise relations

`exercise_relations` links two exercises, one way:

- `progression`: the second is a harder next step of the first.
- `modification`: the second is an easier or adjusted version of the first.
- `alternative`: any other exercise, in either direction.

An exercise can have any number of each. A pair cannot repeat the same type, and
an exercise cannot relate to itself. Alternatives live here, not in the plan.

### Why plans take two tables and three views

A plan changes while the workouts done under it must not. So what is stored is
split by how it changes, and what is read is computed from that.

| | Kind | Answers | Changes |
| --- | --- | --- | --- |
| `plans` | table | Which plans exist, and since when? One row per plan: `slug` (permanent), `name` (display), `started_on`. | Edited in place |
| `plan_versions` | table | What did the plan say at the time? One full snapshot per change. Workouts point here. | Only added to |
| `current_plans` | view | What is the plan now? One row per plan, its latest version. | Computed |
| `current_plan_sessions` | view | Where am I in it? One row per session: its exercises, times done, last done. | Computed |
| `current_plan_exercises` | view | What exactly do I do? One row per exercise, in order. | Computed |

With `plans` alone, editing a session would rewrite what past workouts had
followed. With `plan_versions` alone, the name and start date would be repeated in
every version. The views store nothing, so they cannot be out of date. To look at
the plan, start with `current_plan_sessions`; `body` is for functions.

### Plan versions

Plans are versioned like Git commits, with linear history. Each change inserts a
full, immutable snapshot into `plan_versions`, and the latest one is the current
plan (`current_plans`). Diffs are computed when needed, never stored. Updates and
deletes of versions are refused.

The body lists session keys and their exercise ids, in the shape of
[docs/schemas/plan-body.schema.json](docs/schemas/plan-body.schema.json):

```json
{"phase": "Base", "sessions": {"leg": {"exercise_ids": [1, 2, 3]}}}
```

`commit_plan_version(plan_slug, body, change_note, plan_owner)` is the only way
to write a version. It checks the body and that every exercise exists and belongs
to the plan's owner, then assigns the next version number. Create the plan in
`plans` first. `plan_owner` defaults to the signed-in user; scripts run as the
project owner pass it.

### Load convention

Sets store one load as two columns:

- `load_lb`: the total external load in pounds. Bodyweight never counts. A barbell
  includes the bar, and a `dumbbell_pair` or `kettlebell_pair` counts both.
  Negative means assistance. Never 0.
- `load_type`: one of the `ref_load_types` rows, such as `barbell`, `dumbbell_pair`,
  `machine` or `band`.

Both null means no external load. A `load_type` without `load_lb` means the set was
loaded and the weight is not known: the agent asks for it once, then saves it blank.
Pounds only. Anything extra, such as a plate hung from the elbow,
goes in `notes`.

| Example | `load_lb` | `load_type` |
| --- | --- | --- |
| Back squat, 60 lb per side on a 45 lb bar | 165 | `barbell` |
| Bulgarian split squat, 30 lb dumbbell per hand | 60 | `dumbbell_pair` |
| Push-up | null | null |
| Assisted pull-up, 40 lb machine assist | -40 | `machine` |
| Pallof press on a cable, weight not recorded | null | `cable` |

### Validation

A trigger checks each set against its exercise's log format and laterality. It
names no exercise or format, so adding one needs no change to it.

### Flow

1. **Commit a plan version:** `select commit_plan_version('base', '{...}', 'note');`
2. **Start a workout:** insert a row into `workouts` with the current
   `plan_version_id` from `current_plans` and the `session_key`.
3. **Log sets:** insert one row per set into `sets`.

Or do steps 2 and 3 in one call with `log_workout(workout, overwrite)`, which
saves the whole workout or nothing. It takes standard values only (total load,
one row per set and side, exercise slugs), so any shorthand is converted before
the call. Its format is described in
[the migration](supabase/migrations/20261219220000_log_workout.sql).

As a signed-in user, `owner_id` fills itself in. See
[supabase/examples/workouts/example.sql](supabase/examples/workouts/example.sql)
for a whole workout.

Past workouts with no plan go in through a copy of
[supabase/examples/workouts/backfill.sql](supabase/examples/workouts/backfill.sql),
one file per week, safe to edit and rerun. An exercise missing from the library
stops the run and is reported with the closest ones, from
`suggest_exercises(typed)`. That compares spelling (`pg_trgm`), not meaning, so it
suggests and never switches.

### Querying

Four views, all under the same RLS as the tables:

| View | One row per |
| --- | --- |
| `current_plans` | Plan, with its latest version, start date and a list of its sessions |
| `current_plan_sessions` | Session of the current plan, with its exercises, how often and when it was last done |
| `current_plan_exercises` | Exercise of each session of the current plan, in order, with its name, log format and laterality |
| `set_log` | Set performed, with its workout, plan version and exercise |

```sql
-- last 20 sets of one exercise
select performed_at, set_number, side, reps, load_lb, load_type
from set_log where exercise_slug = 'back_squat'
order by performed_at desc, set_number, side limit 20;
```

An app or agent acting for a user (logging sets, building a Notion page,
sending a reminder) uses the Supabase API with that user's access token, so it
can only ever see and write that user's data:

```sh
curl "$SUPABASE_URL/rest/v1/set_log?exercise_slug=eq.back_squat&order=performed_at.desc" \
  -H "apikey: $SUPABASE_ANON_KEY" -H "Authorization: Bearer $USER_ACCESS_TOKEN"
```

A pre-workout brief with targets is planned, see `docs/TODO.md`.

## Agent

`workout log` saves one workout from notes as people write them, with shorthand
and typos. `workout chat` answers questions about past workouts, and logs too.

```
squat 60x6, progress to 60x7
b squat on ez bar 20x10, 20x9, 20x8
```

Before saving, code shows what will be stored, one row per exercise, and Claude
adds a remark:

```
Exercise                  Sets  Reps      Total weight  Equipment
------------------------  ----  --------  ------------  -------------------------
Squat                     3     6         165 lb        barbell
Split Squat (each side)   3     10, 9, 8  60 lb         ez bar (usually dumbbell pair)

Notes: squat: progress to 60x7

Split squat on an EZ bar today, so 2 x 20 + 20 = 60 lb. Type y to save.
```

The table is the truth: it is built by code from the exact rows to be saved.
Claude's remark only points at it: a swap, something vague, a habit worth
remembering. Only the user's `y`, handled by code, saves. Claude cannot.

A session can be logged bit by bit. The table comes once every exercise the plan
has for that session is logged, or when the user says they are done.

| Step | Where | By |
| --- | --- | --- |
| Read the notes into fields, as written | `parse.py` | Claude, with a fixed output schema |
| Total weight, sides, default sets, what is missing | `convert.py` | Code |
| Review table | `convert.py` | Code |
| Remark on anything worth a second look | `agent.py` | Claude |
| Type `y` | `cli.py` | The user |
| Check and save, all or nothing | `log_workout` | Postgres |

Both commands run the agent (`agent.py`): Claude picks from four tools
(`get_plan`, `get_history`, `log_notes`, `remember`) until it can answer.
`remember` asks the user inside the tool before it changes anything.

How someone writes their logs is data, in `conventions.json` (copy
`conventions.example.json`): default sets, per side or total, bar weights, usual
equipment, nicknames. `remember` adds to it. The database only gets standard values.

Workouts on or after the plan's `started_on` are stamped with its current version.
Earlier ones are saved without a plan.

The agent signs in as the user, so row level security applies to it.

```sh
cp .env.example .env                          # fill in
uv run --env-file .env workout log notes.txt  # or without a file, to paste notes
uv run --env-file .env workout chat
uv run pytest
uv run --env-file .env python evals/run.py    # calls the Claude API
```

## Changing data

| What | Where it lives | How it changes |
| --- | --- | --- |
| Schema | `supabase/migrations/` | A new migration, then `db push --remote` |
| Reference values (`ref_` tables) | `supabase/migrations/` | A new migration with the `insert` |
| Exercise library | `supabase/scripts/library/*.sql` (not in Git) | Edit the file, run it |
| Plans | `supabase/scripts/plans/<plan>.sql` (not in Git) | Edit the file, run it |
| Workouts and sets | the database only | Inserted by an app, or by scripts as in `supabase/examples/workouts/`; never in Git |

The library and plan files are declarative and safe to rerun: each describes how
things should be, and a run only changes what differs. A library file upserts its
exercises by slug. A plan file holds every session of the plan, by slug, and
commits a new version only when the sessions differ from the current version.
Refer to exercises by slug, never by id: ids differ between databases.

Scripts run as the project owner, so each one names the user it writes for by
email, through `owner_id_for('you@example.com')`. Copy the files in
`supabase/examples/` to `supabase/scripts/` to start your own.

```sh
npx supabase db query --remote -f supabase/scripts/library/<file>.sql
npx supabase db query --remote -f supabase/scripts/plans/<plan>.sql
```

Leave out `--remote` to load the local database. Load the library files first: a
plan that names an exercise missing from the library fails.

## Local setup

Needs Docker and Node. The Supabase CLI runs through `npx`. The full local stack
needs about 8 GB of Docker images; Postgres alone is 1.6 GB.

```sh
# Postgres only, enough for the tests
npx supabase start -x gotrue,realtime,storage-api,imgproxy,kong,mailpit,postgrest,postgres-meta,studio,edge-runtime,logflare,vector,supavisor
npx supabase db reset  # recreate the database from the migrations
npx supabase test db   # run the pgTAP tests, on a freshly reset database

# try it with the example data
for f in demo_user library/example plans/example workouts/example; do
  npx supabase db query -f supabase/examples/$f.sql
done
npx supabase db query "select * from set_log" -o table

npx supabase stop
```

Locally, users are plain rows in `auth.users` (see `demo_user.sql`); signing in
needs the auth service, which the command above leaves out.

## Hosted setup

1. Create a Supabase project, then `npx supabase link` and
   `npx supabase db push --remote`.
2. **Authentication > Users > Add user:** create your own user, with "Auto
   Confirm User" checked.
3. **Authentication > Sign In / Providers:** turn off "Allow new users to sign
   up" until there is an app that should take sign-ups.
4. Put that user's email into your scripts' `owner_id_for(...)` and load them.

Change the schema with a new migration (`npx supabase migration new <name>`), and
never edit one that has been applied to the remote project.
