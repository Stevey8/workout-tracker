# workout-tracker

A personal workout tracker on Supabase Postgres. The database holds the exercise
library, the training plan and its history, and the log of each workout. There
is no app yet: everything below is tables, views and functions.

## Layout

```
supabase/migrations/     the schema: the initial migration and later changes
supabase/tests/          pgTAP tests
supabase/scripts/        library and plan files, run by hand (never run by Supabase)
supabase/config.jsonc    local Supabase settings
docs/schemas/            JSON Schema of a plan version body
docs/TODO.md             left out of v1
docs/LEG_DAY.md          notes on the current leg day, not loaded anywhere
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
| Log | `sets` | One row per set actually performed. |

### Lookup lists

Tables starting with `ref_` hold reference data, so they sit together in the
Table Editor. Each is keyed by its value as text (`id`), so a row that uses one
stores the readable value itself. Four of them hold allowed values as rows, each
with a description:

| Table | Values of | Rows |
| --- | --- | --- |
| `ref_load_types` | `sets.load_type` | `barbell`, `dumbbell_pair`, `machine`, `band`, … (12) |
| `ref_laterality_types` | `exercises.laterality` | `bilateral`, `per_side`, `alternate_side` |
| `ref_relation_types` | `exercise_relations.relation_type` | `progression`, `modification`, `alternative` |
| `ref_workout_sources` | `workouts.source` | `manual`, `apple_health` |

Add, rename or delete a row to change them, with no migration. A rename updates
the rows that use it; a value in use cannot be deleted. The fifth,
`ref_log_formats`, works the same way and is described below; its `id` is the
value of `exercises.log_format`.

`metric_mode` (`required`, `optional`, `none`) stays an enum: the validation is
written in exactly these three values, so a new one would need new code anyway.

### Log formats

A log format says what a set of an exercise records. Each metric (`reps`, `duration`,
`distance`, `load`) is `required`, `optional` or `none`:

| Format | reps | duration | distance | load |
| --- | --- | --- | --- | --- |
| `weight_reps` | required | none | none | required |
| `bodyweight_reps` | required | none | none | optional |
| `carry` | none | optional | optional | required |
| `hold` | none | required | none | optional |
| `cardio` | none | optional | optional | none |

These five rows are reference data in the migrations. A new format over these
metrics is a new row, with no code change. Every set also needs at least one of
reps, duration or distance, which covers carries and cardio.

### Laterality

Each exercise has a `laterality`:

- `bilateral`: both sides work together, as in a squat or bench press.
- `per_side`: each side is worked on its own. Two target sets mean two per side,
  logged as four sets.
- `alternate_side`: sides alternate within a set, and reps are the total. Twelve
  reps are six per side.

### Exercise relations

`exercise_relations` links two exercises, one way:

- `progression`: the second is a harder next step of the first.
- `modification`: the second is an easier or adjusted version of the first.
- `alternative`: any other exercise, in either direction.

An exercise can have any number of each. A pair cannot repeat the same type, and
an exercise cannot relate to itself. Alternatives live here, not in the plan.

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

`commit_plan_version(plan_slug, body, change_note)` is the only way to write a
version. It checks the body and that every exercise exists, then assigns the next
version number. Create the plan in `plans` first.

### Load convention

Sets store one load as two columns:

- `load_lb`: the total external load in pounds. Bodyweight never counts. A barbell
  includes the bar, and a `dumbbell_pair` or `kettlebell_pair` counts both.
  Negative means assistance. Never 0.
- `load_type`: one of the `ref_load_types` rows, such as `barbell`, `dumbbell_pair`,
  `machine` or `band`.

Both null means no external load. Each needs the other, except for load types
marked `load_lb_optional`, such as `band` when its resistance is unknown. That
flag is a column of `ref_load_types`, so no load type is named in code. Pounds only. Anything extra,
such as a plate hung from the elbow, goes in `notes`.

| Example | `load_lb` | `load_type` |
| --- | --- | --- |
| Back squat, 60 lb per side on a 45 lb bar | 165 | `barbell` |
| Bulgarian split squat, 30 lb dumbbell per hand | 60 | `dumbbell_pair` |
| Push-up | null | null |
| Assisted pull-up, 40 lb machine assist | -40 | `machine` |
| Band pull-apart, resistance unknown | null | `band` |

### Validation

A trigger checks each set against its exercise's log format: `required`
metrics must be present, `none` metrics must be absent. A set counts as loaded
when it has a `load_type`. The trigger has no rules for any particular exercise
or format, so adding a format needs no change to it.

Every table has row level security without policies, so only the owner can read
or write. This keeps them out of Supabase's public API until policies are added.

### Flow

1. **Commit a plan version:** `select commit_plan_version('base', '{...}', 'note');`
2. **Start a workout:** insert a row into `workouts` with the current
   `plan_version_id` from `current_plans` and the `session_key`.
3. **Log sets:** insert one row per set into `sets`.

The pre-workout brief (targets and the last log of each exercise) is planned for
v2, see `docs/TODO.md`.

## Changing data

| What | Where it lives | How it changes |
| --- | --- | --- |
| Schema | `supabase/migrations/` | A new migration, then `db push --remote` |
| Reference values (`ref_` tables) | `supabase/migrations/` | A new migration with the `insert` |
| Exercise library | `supabase/scripts/library/*.sql` | Edit the file, run it |
| Plans | `supabase/scripts/plans/<plan>.sql` | Edit the file, run it |
| Workouts and sets | the database only | Inserted by hand or by scripts; never in Git |

The library and plan files are declarative and safe to rerun: each describes how
things should be, and a run only changes what differs. A library file upserts its
exercises by slug. A plan file holds every session of the plan, by slug, and
commits a new version only when the sessions differ from the current version.
Refer to exercises by slug, never by id: ids differ between databases.

```sh
npx supabase db query --remote -f supabase/scripts/library/leg.sql   # library first
npx supabase db query --remote -f supabase/scripts/plans/base.sql
```

Leave out `--remote` to run them locally.

## Local setup

Needs Docker and Node. The Supabase CLI runs through `npx`. The full local stack
needs about 8 GB of Docker images; Postgres alone is 1.6 GB.

```sh
# Postgres only, enough for the tests
npx supabase start -x gotrue,realtime,storage-api,imgproxy,kong,mailpit,postgrest,postgres-meta,studio,edge-runtime,logflare,vector,supavisor
npx supabase db reset  # recreate the database from the migrations
npx supabase test db   # run the pgTAP tests, on a freshly reset database
npx supabase stop
```

Change the schema with a new migration (`npx supabase migration new <name>`), and
never edit one that has been applied to the remote project.
