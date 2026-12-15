# workout-tracker

A personal workout tracker on Supabase Postgres. The database holds the exercise
library, the training plan and its history, the brief before each workout and
the log after it. There is no app yet: everything below is tables, views and
functions.

## Layout

```
supabase/migrations/     the schema, one initial migration
supabase/tests/          pgTAP tests
supabase/config.jsonc    local Supabase settings
docs/schemas/            JSON Schema of a plan version body
docs/TODO.md             left out of v1
docs/LEG_DAY.md          notes on the current leg day, not loaded anywhere
```

## Architecture

```
exercise library  ->  plan  ->  pre-workout brief  ->  post-workout log
(+ tracking profiles,  (versions)   (workouts,            (sets)
   relations)                       brief_items)
```

### Layers

| Layer | Tables | Holds |
| --- | --- | --- |
| Library | `tracking_profiles`, `exercises`, `exercise_relations` | What exercises exist and how each is measured. Edited in place. |
| Plan | `plans`, `plan_versions` | Session templates: which exercises each session can include. No sets, reps or loads. |
| Brief | `workouts`, `brief_items` | One workout, stamped with a plan version, and its targets. |
| Log | `sets` | One row per set actually performed. |

### Lookup lists

`load_types`, `laterality_types` and `relation_types` hold the allowed values of
`load_type`, `laterality` and `relation_type` as rows, each with a description.
Add, rename or delete a row to change them, with no migration. A rename updates
the rows that use it; a value in use cannot be deleted.

### Tracking profiles

A profile says how an exercise is measured. Each metric (`reps`, `duration`,
`distance`, `load`) is `required`, `optional` or `none`:

| Profile | reps | duration | distance | load |
| --- | --- | --- | --- | --- |
| `weight_reps` | required | none | none | required |
| `bodyweight_reps` | required | none | none | optional |
| `carry` | none | optional | optional | required |
| `hold` | none | required | none | optional |
| `cardio` | none | optional | optional | none |

These five rows are reference data in the migration. A new profile over these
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

Briefs and sets store one load as two columns:

- `load_lb`: the total external load in pounds. Bodyweight never counts. A barbell
  includes the bar, and a `dumbbell_pair` or `kettlebell_pair` counts both.
  Negative means assistance. Never 0.
- `load_type`: one of the `load_types` rows, such as `barbell`, `dumbbell_pair`,
  `machine` or `band`.

Both null means no external load. Each needs the other, except that a band may
have no `load_lb` when its resistance is unknown. Pounds only. Anything extra,
such as a plate hung from the elbow, goes in `notes`.

| Example | `load_lb` | `load_type` |
| --- | --- | --- |
| Back squat, 60 lb per side on a 45 lb bar | 165 | `barbell` |
| Bulgarian split squat, 30 lb dumbbell per hand | 60 | `dumbbell_pair` |
| Push-up | null | null |
| Assisted pull-up, 40 lb machine assist | -40 | `machine` |
| Band pull-apart, resistance unknown | null | `band` |

### Validation

A trigger checks each set against its exercise's tracking profile: `required`
metrics must be present, `none` metrics must be absent. A set counts as loaded
when it has a `load_type`. The trigger has no rules for any particular exercise
or profile, so adding a profile needs no change to it. Briefs are not checked
against profiles yet.

Every table has row level security without policies, so only the owner can read
or write. This keeps them out of Supabase's public API until policies are added.

### Flow

1. **Commit a plan version:** `select commit_plan_version('base', '{...}', 'note');`
2. **Create a brief:** `select create_brief('base', 'leg', '2026-12-20');` creates a
   workout stamped with the current version and copies the session's exercises
   into `brief_items` with empty targets. Fill in the targets.
3. **Read the brief:** `brief_view` shows each item with the sets from the last
   workout that logged that exercise, on or before the brief's day.
4. **Log sets:** insert one row per set into `sets`.

## Local setup

Needs Docker and Node. The Supabase CLI runs through `npx`. The full local stack
needs about 8 GB of Docker images; Postgres alone is 1.6 GB.

```sh
# Postgres only, enough for the tests
npx supabase start -x gotrue,realtime,storage-api,imgproxy,kong,mailpit,postgrest,postgres-meta,studio,edge-runtime,logflare,vector,supavisor
npx supabase db reset  # recreate the database from the migration
npx supabase test db   # run the pgTAP tests
npx supabase stop
```

Change the schema with a new migration (`npx supabase migration new <name>`), and
never edit one that has been applied to the remote project.
