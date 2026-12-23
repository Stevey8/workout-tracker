# workout-tracker

A workout tracker backend on Supabase: Postgres, Auth and row level security.
The database holds a shared starter library and each user's own exercises, their
routines and every version of them, and the log of every workout. A small Python
agent on top logs workouts from plain notes and answers questions about them.
There is no app yet: the rest is tables, views and functions, reachable from the
Supabase API as a signed-in user, or with full access as the project owner.

## Layout

```
supabase/migrations/     the schema, as versioned migrations
supabase/tests/          pgTAP tests
supabase/examples/       example user, library, routine and workout files to load and copy
supabase/scripts/        my own library, routine and workout files (ignored by Git)
supabase/config.jsonc    local Supabase settings
src/workout_agent/       the Python agent: log from notes, ask questions
tests/                   its tests, no network
evals/                   how well it reads real notes (the notes are ignored by Git)
conventions.example.json how one user writes their logs
docs/glossary.md         what each term means: routine, slot, composite, cycle, ...
docs/erd.mmd             the schema as a Mermaid ER diagram
docs/schema-reconciliation.md  how the schema got to routines, starters and session types
docs/TODO.md             next steps and later ideas
```

## Architecture

New to the terms? Start with [docs/glossary.md](docs/glossary.md). Every table and
column also has a comment in the database, shown in the Supabase Table Editor.

```
exercise library  ->  routine      ->  workout session  ->  sets
(starters + own,      (versions,       (a session type,
 relationships)        sessions,        maybe a routine
                       slots)           session)
```

### Layers

| Layer | Tables | Holds |
| --- | --- | --- |
| Library | `exercises`, `exercise_notes`, `exercise_relationships` | What exercises exist and what a set of each records: starters shared by everyone, plus each user's own. |
| Routine | `routines`, `routine_versions`, `routine_sessions`, `routine_exercises`, `slot_assignments` | Session templates: which exercises (slots) each session has, in order. No sets, reps or loads. |
| Workout | `workout_sessions` | One workout: its date, its session type, and the routine session it followed, if any. |
| Log | `sets` | One row per set actually performed, or per side of it for a `per_side` exercise. |
| Program | `programs`, `cycles`, `prescriptions`, `rep_max_records` | Placeholders for planned doses and rep maxes. Nothing writes to them yet. |

`profiles` holds per-user settings: for now the time zone, which turns
`performed_at` into `session_date` and decides "today". No row means
America/New_York.

### Data model

A snowflake schema: `sets` is the fact table, one row per set performed. Its
dimensions are the workout session (out to its session type, and to the routine
session, version and routine it followed), the exercise (out to its log format and
laterality), the slot it filled and the load type. The `ref_` tables are the outer
dimensions. [docs/erd.mmd](docs/erd.mmd) has every table and column.

### Starters and users' own rows

Users are Supabase Auth users (`auth.users`); their settings are in `profiles`.

- **Starter rows** (`user_id` null) in `exercises`, `ref_session_types` and
  `exercise_relationships` are shared by every user and read-only to them. A user
  logs and plans with a starter as it is, and keeps their own notes and cues on
  it in `exercise_notes`. Starters change only through a migration (with
  `tracker.maintenance` on); a trigger refuses anything else, the project owner
  included.
- **Every other row has `user_id`,** which defaults to the signed-in user
  (`auth.uid()`). Slugs are unique per user and cannot repeat a starter's slug,
  so `back_squat` always means the starter.
- **Row level security** gives a signed-in user the starters and their own rows,
  in every table and view. Rows for someone else are refused.
- **Composite foreign keys** (`id, user_id`) keep rows from mixing users: a set
  can only use its user's workout and slot, a workout its user's routine session.
  A link to an exercise or a session type may point at a starter; RLS checks that
  it is a starter or the user's own. Foreign key checks ignore RLS, so these hold
  even for the project owner.
- **Deleting a user deletes all of their rows,** routine versions included.

### Access

| Who | Connects with | Sees |
| --- | --- | --- |
| Project owner | Dashboard, SQL editor, `npx supabase … --remote`, service role key | Everything. RLS does not apply. |
| Signed-in user, or an app or agent acting for them | Supabase API with the anon key plus the user's access token | Starters and their own rows |
| Anyone else | Supabase API with the anon key alone | Nothing: `anon` has no table access at all |

On top of RLS, least privilege: `anon` has no grants, signed-in users cannot
write the shared `ref_` tables or truncate (which RLS does not cover), and the
functions they can call are `log_workout`, `commit_routine_version`,
`link_workout`, `create_routine_from_session` and `suggest_exercises`. The service
role key bypasses everything, so it never goes into a frontend or a repo.

### Lookup lists

Tables starting with `ref_` hold reference data, so they sit together in the
Table Editor.

| Table | Values of | Rows |
| --- | --- | --- |
| `ref_log_formats` | `exercises.log_format` | `weight_reps`, `bodyweight_reps`, `carry`, `hold`, `cardio` |
| `ref_laterality_types` | `exercises.laterality` | `bilateral`, `per_side`, `alternate_side` |
| `ref_load_types` | `sets.load_type` | `barbell`, `dumbbell_pair`, `machine`, `band`, … (13) |
| `ref_workout_sources` | `sets.source_id` | `apple_health`; no source means entered by hand |
| `ref_session_types` | `workout_sessions` and `routine_sessions` | 16 starters (`lower`, `upper`, `core`, `full_body`, `plyo`, `run`, `mobility_stretch`, …) plus each user's own |

The first three are keyed by their value as text (`id`), so a row that uses one
stores the readable value itself. The project owner changes them with a migration;
a rename updates the rows that use it, and a value in use cannot be deleted.
Session types have a `slug`, a `name` and a `category` (`strength`, `power`,
`cardio`, `mobility`). A user adds their own type as a row with their `user_id`.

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

These rows are reference data in the migrations. A new format is a new row, with
no code change.

An exercise with `is_composite` is a fixed sequence logged as one thing (such as
a wrist circuit): its reps are rounds, and its parts are in its `description`.

### Laterality

Each exercise has a `laterality`:

- `bilateral`: both sides work together, as in a squat or bench press.
- `per_side`: each side is worked on its own. Two target sets mean two per side,
  logged as four rows: sets 1 and 2, each with `side` `left` and `right`.
- `alternate_side`: sides alternate within a set, and reps are the total. Twelve
  reps are six per side.

`sets.side` is required for `per_side` and null for the others. That rule is
`side_mode` in `ref_laterality_types`, checked by the same trigger as the metrics.

### Exercise relationships

`exercise_relationships` links two exercises:

- `progression`: from easier to harder. Read backwards, it is a modification;
  the `exercise_links` view shows both directions.
- `alternative`: either can stand in for the other (stored once, smaller id first).
- `component`: the second is a part of the first, a composite exercise.

Starter relationships are shared; a user can add their own, also between starters.

### Routines

A routine changes while the workouts done under it must not. So what is stored
is split by how it changes, and what is read is computed from that.

| | Kind | Holds |
| --- | --- | --- |
| `routines` | table | One row per routine: `slug` (permanent), `name` (display). Edited in place. |
| `routine_versions` | table | One row per version, numbered, with a `change_note`. |
| `routine_sessions` | table | The sessions of a version, each with a `name` and a session type (not null). |
| `routine_exercises` | table | The slots of a session: one exercise each, with a suggested order. |
| `slot_assignments` | table | Later swaps of a slot's exercise, from a date on. Only added to. |
| `current_routines` | view | Each routine's latest version, its sessions, and when it was started and last used. |
| `current_routine_sessions` | view | Each session of the current version: its type, exercises, times done, last done. |
| `current_routine_exercises` | view | Each slot of the current version, in order, with its exercise today. |

`commit_routine_version(routine_slug, body, change_note, routine_user)` is the
only way to write a version. The body lists each session's exercise ids, and its
type when that differs from the session's name:

```json
{"sessions": {"leg": {"type": "lower", "exercise_ids": [1, 2, 3]}, "core": {"exercise_ids": [4, 5]}}}
```

It checks the body, the exercises and the session types. While no workout follows
the latest version, it rewrites that version in place; after that, it commits a
new one, so past workouts keep what they followed. When a routine was started and
last used come from its workouts (`routine_version_dates`), never typed in. Create
the routine in `routines` first. `routine_user` defaults to the signed-in user;
scripts run as the project owner pass it.

### Workout sessions

Every workout has a session type. It may also follow a routine session, and then
it takes that session's type, and each of its sets is matched to the slot for its
exercise. The link is optional and can change later: `link_workout(workout, routine
session)` adds, changes or removes it, and rematches the sets.
`create_routine_from_session` turns a logged workout into a routine session.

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

1. **Save a routine version:** `select commit_routine_version('base', '{...}', 'note');`
2. **Log a workout:** `log_workout(workout, overwrite)` saves the whole workout or
   nothing. The workout names `routine` and `routine_session`, or just a `type`
   (`full_body` when neither is given), and lists its sets by exercise slug.
   It takes standard values only (total load, one row per set and side), so any
   shorthand is converted before the call. Its format is described in
   [the migration](supabase/migrations/20261221180000_functions_and_views.sql).

Inserting into `workout_sessions` and `sets` directly works too: as a signed-in
user, `user_id` fills itself in. See
[supabase/examples/workouts/example.sql](supabase/examples/workouts/example.sql).

Past workouts with no routine go in through a copy of
[supabase/examples/workouts/backfill.sql](supabase/examples/workouts/backfill.sql),
one file per week, safe to edit and rerun. An exercise missing from the library
stops the run and is reported with the closest ones, from
`suggest_exercises(typed)`. That compares spelling (`pg_trgm`), not meaning, so it
suggests and never switches.

### Querying

The views run under the same RLS as the tables:

| View | One row per |
| --- | --- |
| `exercise_library` | Exercise the user can log, starter or own, with their own notes and cues |
| `exercise_links` | Relationship between two exercises, read in both directions |
| `current_routines` | Routine, with its latest version, its sessions, when it was started and last used |
| `current_routine_sessions` | Session of a current routine, with its type, exercises, how often and when it was last done |
| `current_routine_exercises` | Slot of each session of a current routine, in order, with its exercise |
| `set_log` | Set performed, with its workout, session type, routine session and exercise |

```sql
-- last 20 sets of one exercise
select session_date, set_number, side, reps, load_lb, load_type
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
leg, 2026-12-14, routine base

Exercise                  Sets  Reps      Total weight  Equipment
------------------------  ----  --------  ------------  -------------------------
Back Squat                3     6         165 lb        barbell
Split Squat (each side)   3     10, 9, 8  60 lb         ez bar (usually dumbbell pair)

Notes: back_squat: progress to 60x7

Split squat on an EZ bar today, so 2 x 20 + 20 = 60 lb. Type y to save.
```

The table is the truth: it is built by code from the exact rows to be saved.
Claude's remark only points at it: a swap, something vague, a habit worth
remembering. Only the user's `y`, handled by code, saves. Claude cannot.

A short name means the exercise the context points to: "squat" in a routine
session that has `back_squat` is the back squat. A workout follows the routine
only when the notes name one of its sessions, or do its exercises; otherwise
Claude picks a session type from what was done, helped by the type each exercise
was usually logged under, and `full_body` when nothing fits.

A session can be logged bit by bit. The table comes once every exercise of its
routine session is logged, or when the user says they are done.

| Step | Where | By |
| --- | --- | --- |
| Read the notes into fields, as written | `parse.py` | Claude, with a fixed output schema |
| Total weight, sides, default sets, what is missing | `convert.py` | Code |
| Review table | `convert.py` | Code |
| Remark on anything worth a second look | `agent.py` | Claude |
| Type `y` | `cli.py` | The user |
| Check and save, all or nothing | `log_workout` | Postgres |

Both commands run the agent (`agent.py`): Claude picks from four tools
(`get_routine`, `get_history`, `log_notes`, `remember`) until it can answer.
`remember` asks the user inside the tool before it changes anything.

How someone writes their logs is data, in `conventions.json` (copy
`conventions.example.json`): default sets, per side or total, bar weights, usual
equipment, nicknames. `remember` adds to it. The database only gets standard
values. The time zone comes from the user's profile, else from the conventions.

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
| Reference values and starters | `supabase/migrations/` | A new migration with the `insert`, with `tracker.maintenance` on for starters |
| Exercise library | `supabase/scripts/library/*.sql` (not in Git) | Edit the file, run it |
| Routines | `supabase/scripts/routines/<routine>.sql` (not in Git) | Edit the file, run it |
| Workouts and sets | the database only | Logged by the agent or an app, or by scripts as in `supabase/examples/workouts/`; never in Git |

The library and routine files are declarative and safe to rerun: each describes
how things should be, and a run only changes what differs. A library file upserts
its exercises by slug. A routine file holds every session of the routine, with its
type and exercises by slug, and saves only when the sessions differ from the
current version. Refer to exercises by slug, never by id: ids differ between
databases. Starters need no library row.

Before adding a starter in a later migration, check users' slugs: a user who
already has it is merged into the new starter with `merge_into_starter` (or
`merge_session_type_into_starter`), which moves their sets, slots and notes.

Scripts run as the project owner, so each one names the user it writes for by
email, through `user_id_for('you@example.com')`. Copy the files in
`supabase/examples/` to `supabase/scripts/` to start your own.

```sh
npx supabase db query --remote -f supabase/scripts/library/<file>.sql
npx supabase db query --remote -f supabase/scripts/routines/<routine>.sql
```

Leave out `--remote` to load the local database. Load the library files first: a
routine that names an exercise missing from the library fails.

## Local setup

Needs Docker and Node. The Supabase CLI runs through `npx`. The full local stack
needs about 8 GB of Docker images; Postgres alone is 1.6 GB.

```sh
# Postgres only, enough for the tests
npx supabase start -x gotrue,realtime,storage-api,imgproxy,kong,mailpit,postgrest,postgres-meta,studio,edge-runtime,logflare,vector,supavisor
npx supabase db reset  # recreate the database from the migrations
npx supabase test db   # run the pgTAP tests, on a freshly reset database

# try it with the example data
for f in demo_user library/example routines/example workouts/example workouts/backfill; do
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
4. Put that user's email into your scripts' `user_id_for(...)` and load them.

Change the schema with a new migration (`npx supabase migration new <name>`), and
never edit one that has been applied to the remote project.
