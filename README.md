# workout-tracker

A workout tracker backend on Supabase: Postgres, Auth and row level security.
It holds a shared starter library, each user's own exercises, routines and
schedules, and every workout they log. A small Python agent logs workouts from
plain notes and answers questions about them. There is no app yet.

## Layout

```
supabase/migrations/     the schema, as versioned migrations
supabase/tests/          pgTAP tests
supabase/examples/       example user, library, routine, schedule and workout files to load and copy
supabase/scripts/        my own library, routine and workout files (ignored by Git)
supabase/config.jsonc    local Supabase settings
src/workout_agent/       the Python agent: log from notes, ask questions
tests/                   its tests, no network
evals/                   how well it reads real notes (the notes are ignored by Git)
conventions.example.json how one user writes their logs
reference/glossary.md    what each table and field means
reference/erd.mmd        the schema as a Mermaid ER diagram
```

## Schema

What each table and field means is in [reference/glossary.md](reference/glossary.md);
[reference/erd.mmd](reference/erd.mmd) has every table and column. Every table and
column also has a comment in the database, shown in the Supabase Table Editor.

### Users and their rows

- **Users** are Supabase Auth users (`auth.users`). `profiles` holds their time
  zone, which decides `session_date` and "today"; no row means America/New_York.
- **Starter rows** (`user_id` null) in `exercises`, `ref_session_types` and
  `exercise_relationships` are shared by every user and read-only to them. They
  change only through a migration, with `tracker.maintenance` on.
- **Every other row has `user_id`,** defaulting to the signed-in user
  (`auth.uid()`). Slugs are unique per user and cannot repeat a starter's, so
  `back_squat` always means the starter.
- **Row level security** gives a signed-in user the starters and their own rows,
  in every table and view.
- **Composite foreign keys** (`id, user_id`) keep rows from mixing users, even
  for the project owner.
- **Deleting a user deletes all of their rows.**

### Access

| Who | Connects with | Sees |
| --- | --- | --- |
| Project owner | Dashboard, SQL editor, `npx supabase … --remote`, service role key | Everything. RLS does not apply. |
| Signed-in user, or an app or agent acting for them | Supabase API with the anon key plus the user's access token | Starters and their own rows |
| Anyone else | Supabase API with the anon key alone | Nothing |

Signed-in users cannot write the `ref_` lookup tables or truncate, and can call
only the functions below. The service role key bypasses everything, so it never
goes into a frontend or a repo.

### Functions

| Function | Does |
| --- | --- |
| `commit_routine_version(routine_slug, body, change_note, routine_user)` | The only way to write a routine version. Edits the latest version in place until a workout follows it, then commits a new one. |
| `log_workout(workout, overwrite)` | Saves a whole workout or nothing, in standard values (total load, one row per set and side). Its format is in [the migration](supabase/migrations/20261221180000_functions_and_views.sql). |
| `save_routine_schedule(routine_slug, starts_on, ends_on, plan, notes, routine_user)` | Saves one schedule period, replacing the one that starts the same day. |
| `link_workout(workout, routine_session)` | Adds, changes or removes the routine session a workout followed. |
| `create_routine_from_session(...)` | Turns a logged workout into a routine session. |
| `suggest_exercises(typed)` | The closest exercises by spelling (`pg_trgm`), for typos. It suggests, never switches. |

A routine version's body lists each session's exercise ids, and its type when
that differs from the session's name:

```json
{"sessions": {"leg": {"type": "lower", "exercise_ids": [1, 2, 3]}, "core": {"exercise_ids": [4, 5]}}}
```

`routine_user` defaults to the signed-in user; scripts run as the project owner
pass it.

### Views

The views run under the same RLS as the tables:

| View | One row per |
| --- | --- |
| `exercise_library` | Exercise the user can log, starter or own, with their own notes and cues |
| `exercise_links` | Relationship between two exercises, read in both directions |
| `current_routines` | Routine, with its latest version, its sessions, when it was started and last used |
| `current_routine_sessions` | Session of a current routine, with its type, exercises, how often and when it was last done |
| `current_routine_exercises` | Exercise of each session of a current routine |
| `routine_schedule_progress` | Schedule period, with its plan and the workouts done in it |
| `set_log` | Set performed, with its workout, session type, routine session and exercise |

```sql
-- last 20 sets of one exercise
select session_date, set_number, side, reps, load_lb, load_type
from set_log where exercise_slug = 'back_squat'
order by performed_at desc, set_number, side limit 20;
```

An app or agent acting for a user uses the Supabase API with that user's access
token, so it only ever sees and writes that user's data:

```sh
curl "$SUPABASE_URL/rest/v1/set_log?exercise_slug=eq.back_squat&order=performed_at.desc" \
  -H "apikey: $SUPABASE_ANON_KEY" -H "Authorization: Bearer $USER_ACCESS_TOKEN"
```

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

The table is built by code from the exact rows to be saved; Claude's remark only
points at it. Only the user's `y`, handled by code, saves. Claude cannot.

A workout follows a routine session only when the notes name it or do its
exercises; otherwise Claude picks a session type, `full_body` when nothing fits.
A session can be logged bit by bit: the table comes once every exercise of its
routine session is logged, or when the user says they are done. How a workout's
key is built is under `external_id` in the [glossary](reference/glossary.md).

| Step | Where | By |
| --- | --- | --- |
| Read the notes into fields, as written | `parse.py` | Claude, with a fixed output schema |
| Total weight, sides, default sets, what is missing | `convert.py` | Code |
| Review table | `convert.py` | Code |
| Remark on anything worth a second look | `agent.py` | Claude |
| Type `y` | `cli.py` | The user |
| Check and save, all or nothing | `log_workout` | Postgres |

Both commands run the agent (`agent.py`): Claude picks from six tools
(`get_routine`, `get_history`, `log_notes`, `get_schedule`, `save_schedule`,
`remember`) until it can answer. `get_schedule` shows each routine's plan for the
period and what was done, so the agent can say what is left. `remember` and
`save_schedule` ask the user before they change anything. The agent signs in as
the user, so row level security applies to it.

How someone writes their logs is data, in `conventions.json` (copy
`conventions.example.json`): default sets, per side or total, bar weights, usual
equipment, nicknames. `remember` adds to it.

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
| Schedules | the database; usually planned with the agent | `save_schedule` in chat, or a script as in `supabase/examples/schedules/` |
| Workouts and sets | the database only | Logged by the agent or an app, or by scripts as in `supabase/examples/workouts/`; never in Git |
| Past workouts | a copy of `supabase/examples/workouts/backfill.sql`, one file per week | Edit the file, run it |

The library and routine files are declarative and safe to rerun: each describes
how things should be, and a run only changes what differs. A library file upserts
its exercises by slug. A routine file holds every session of the routine, with its
type and exercises by slug, and saves only when the sessions differ from the
current version. Refer to exercises by slug, never by id: ids differ between
databases. Starters need no library row.

Before adding a starter in a later migration, check users' slugs: a user who
already has it is merged into the new starter with `merge_into_starter` (or
`merge_session_type_into_starter`).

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
for f in demo_user library/example routines/example schedules/example workouts/example workouts/backfill; do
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
