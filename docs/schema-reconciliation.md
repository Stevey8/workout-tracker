# Schema reconciliation: migration plan

Status: **done: applied locally and pushed to the hosted project on 2026-12-22.** The agent, the examples and the scripts use the new names.

The 11 migrations are in `supabase/migrations/` (`20261221100000`…`200000`). The local database is rebuilt from them, every pgTAP test passes, and the dry run (old schema with example data → all 11 steps → checks, rolled back) passed before the push. Differences from the plan below: the views moved to their own last step (step 11, after the drops), D12 is done by `merge_into_starter` itself, a guard trigger stops a script from creating a starter by accident, and there are 16 starter session types, not 15.

- **Target:** [erd.mmd](erd.mmd) and the task brief, as amended by the decisions built into the steps below. `erd.mmd` now matches the database column for column.
- **Hosted:** read-only checks, a backup (schema and data, kept outside the repo), a rehearsal on a local copy of the hosted data, then `db push`. After the push: 3 workouts, 69 sets all matched to slots, 38 own exercises plus 9 starters, 6 routine sessions.
- **Q20, session names to types:** `leg` → `lower`, `arm_care` → `arm`, `spinal_leg_conditioning` → `mobility_stretch`; `plyo`, `core` and `upper` were already types. `squat` was merged into the `back_squat` starter.

The plan below is kept as the record of what was built and why.

## Proposed migration plan

*(Q…)* marks a change that waits on an open question. Steps 1 to 9 go out in one push together with the code (step 12): between step 1 and step 9 the database functions name tables that no longer exist. Steps 1 to 9 work without any of step 10; the old columns simply stay unused.

### Step 1: renames (`…100000_rename_to_routine_and_user_id.sql`)

`ALTER … RENAME` only; no data changes. Constraints, indexes, sequences and triggers are renamed to match.

| Old | New |
|---|---|
| `owner_id` on `exercises`, `exercise_relations`, `plans`, `plan_versions`, `workouts`, `sets` | `user_id` (already not null, default `auth.uid()`, cascading from `auth.users`) |
| `plans` | `routines` |
| `plan_versions`; `plan_id`; `version` | `routine_versions`; `routine_id`; `version_no` (`user_id` stays) |
| `workouts` | `workout_sessions` |
| `sets.workout_id` | `workout_session_id` (the composite FK with `user_id` stays) |
| `exercise_relations`; `relation_type` | `exercise_relationships`; `relationship_type` |

### Step 2: reference and starter data (`…110000_reference_data.sql`)

Already in the file:
- `ref_session_types`: `user_id` nullable (null = starter), `name`, `slug`, `category`, `sort_order` smallint, `is_archived`, timestamps;
- `ref_workout_sources` converted to a bigint `id` with a unique `slug` and a `name`, rows kept.

Still to change:
- `category` CHECK: `strength`, `power`, `cardio`, `mobility` (`sport` parked).
- `exercises.user_id` and `exercise_relationships.user_id` become nullable: null = starter, shared by all (decided 2026-12-22: no system account).
- Insert the 16 starter session types, in this `sort_order`:

  | Category | slug: name |
  |---|---|
  | strength | `lower`: Lower (leg), `upper`: Upper, `chest`: Chest, `back`: Back, `shoulder`: Shoulder, `arm`: Arm, `core`: Core, `full_body`: Full body |
  | power | `plyo`: Plyo, `sprint`: Sprint |
  | cardio | `run`: Run, `bike`: Bike, `swim`: Swim |
  | mobility | `stretch`: Stretch (static), `mobility_stretch`: Mobility/stretch (dynamic), `yoga`: Yoga |

- Insert the starter exercises (confirmed 2026-12-22), each with a short standard `description` and `cues`. A slug names one specific movement. The equipment is recorded on the set (`load_type`), so one row covers barbell, dumbbell and cable variants.

  | slug | name | log format | laterality | description starts |
  |---|---|---|---|---|
  | `bodyweight_squat` | Bodyweight Squat | bodyweight_reps | bilateral | Squat with no added load. |
  | `goblet_squat` | Goblet Squat | weight_reps | bilateral | Squat holding one dumbbell or kettlebell at the chest. |
  | `back_squat` | Back Squat | weight_reps | bilateral | Barbell on the upper back. |
  | `front_squat` | Front Squat | weight_reps | bilateral | Barbell racked on the front of the shoulders. |
  | `bench_press` | Bench Press | weight_reps | bilateral | Flat barbell bench press. |
  | `deadlift` | Deadlift | weight_reps | bilateral | Conventional barbell deadlift. |
  | `shoulder_press` | Shoulder Press | weight_reps | bilateral | Standing overhead press, barbell or dumbbells. |
  | `reverse_fly` | Reverse Fly | weight_reps | bilateral | Bent-over or machine rear-delt fly. |
  | `bicep_curl` | Bicep Curl | weight_reps | bilateral | Standing curl, any equipment. |

- Insert the starter relationships: `user_id` null, both ends starters, in `exercise_relationships` (no `ref_` table). Progression is stored easier → harder only; a modification is that row read backwards. The 3/4 squat is left out for now.

  | from | type | to |
  |---|---|---|
  | `bodyweight_squat` | progression | `goblet_squat` |
  | `goblet_squat` | progression | `back_squat` |
  | `back_squat` | alternative | `front_squat` |

- `exercise_relationships` uniqueness: `unique nulls not distinct (user_id, from_exercise_id, to_exercise_id, relationship_type)`. The old key `(from, to, type)` would stop two users from adding the same link between two starters. A trigger refuses a user's row that repeats a starter row.
- Slugs: unique per owner, with starters counted as one owner, plus a trigger stopping a user's slug from repeating a starter's (exercises and session types). Names are free. Adding starters later (v3 onwards) needs no schema change, only a migration that inserts rows. The same holds for session types. Such a migration must first check users' slugs: a user who already has that slug is either merged into the new starter (`merge_into_starter` for exercises, `merge_session_type_into_starter` for session types, both from step 5), or the starter gets a different slug.
- `ref_load_types`, `ref_laterality_types` and `ref_log_formats` keep their text-slug PKs.
- Parked: hiding a starter for one user (`is_archived` on a starter applies to everyone).

### Step 3: new tables (`…120000_new_tables.sql`)

Already in the file:
- `btree_gist` and unique `sets (id, user_id)`;
- `routine_sessions`: `session_type_id` not null, `name`, `notes`, unique per version;
- `routine_exercises`: one slot per exercise per session, `suggested_order` smallint nullable;
- `slot_assignments`: append-only, unique `(slot, effective_from)`;
- the placeholder program layer:
  - `programs`;
  - `cycles`, with `level` macro/meso/micro, `end_date` not null and no overlap per program and level;
  - `prescriptions`, with `target_reps` nullable and the intensity type and value set together (RPE 1–10, RIR 0–10, %1RM 0–100), unique per slot and microcycle;
- `rep_max_records`: append-only, `source_set_id` unique, `on delete set null`;
- deferrable FKs into the routine tree.

Still to change:
- `slot_assignments.reason` CHECK: `progression`, `modification`, `alternative`.
- New table `exercise_notes (id, user_id not null, exercise_id, notes text, cues text[], created_at, updated_at)`. It is unique on `(user_id, exercise_id)`, and the exercise must be a starter or the user's own. It holds a user's personal notes and extra cues on top of any exercise.
- `rep_max_records.exercise_id` becomes a plain FK, because a user's record may point at a starter.
- `user_id uuid not null default auth.uid()`, cascading from `auth.users`, on `routine_sessions`, `routine_exercises`, `slot_assignments` and `prescriptions`, each with a composite FK `(parent_id, user_id)` to its parent and a unique `(id, user_id)` for its own children. Every user-owned row now carries its owner. Rerun the account-deletion check: if it passes without the deferrable FKs, make them ordinary again.
- New table `profiles (id uuid primary key references auth.users on delete cascade, time_zone text not null default 'America/New_York', created_at, updated_at)`, with `time_zone` checked against `pg_timezone_names` (decided 2026-12-22: per-user time zone throughout). Nothing is added to `auth.users` and there is no trigger on it: a missing profile row means New York.
- Program tables otherwise unchanged. Nothing writes to them in v2. The checks stay strict, because loosening a constraint later is a one-line change. Cycle end dates stay editable.

### Step 4: new columns (`…130000_new_columns.sql`)

Already in the file:
- `exercises.is_composite`;
- `exercise_relationships.id` (new PK) and `position`; the old key `(from, to, type)` is replaced by the per-owner key from step 2;
- `routine_versions.body` made nullable;
- `workout_sessions`: `session_type_id`, `routine_session_id`, `microcycle_id`, `session_date`, `updated_at`;
- `sets`: `set_type` (default `working`), `actual_rpe`, `optional_metrics`, `routine_exercise_id`, `source_id`, `updated_at`;
- `routines.updated_at`.

Still to change: `workout_sessions.session_type_id` is added nullable here and set not null in step 6, after the backfill (decided 2026-12-22: every workout has a session type). `routine_session_id` stays nullable for good. No stored date column is added to routines or versions.

### Step 5: backfill (`…140000_backfill.sql`), changes data, needs your go-ahead

Nothing old is dropped here, so each value can be checked against its source before step 10.

1. **Session types** *(Q20)*: each old key maps to a type through the table you give. A key equal to a starter slug maps to that starter by default. A key mapped to a new type creates a type of your own, with the category you give. An unmapped key stops the step.
2. **Routine sessions and slots** come from each version's `body.sessions`: name = key, notes kept, `suggested_order` = array position.
3. **Workout links:** `session_type_id` from `session_key`; `routine_session_id` from `(plan_version_id, session_key)`. A workout with no `session_key` gets `full_body`, and the step lists those workouts so you can retype them. The step stops with an error if a stamped workout's session is missing from its version.
4. **`session_date`:** `performed_at` in your time zone (`user_time_zone()`), falling back to `created_at` with a notice. `performed_at` (timestamptz, nullable) stays as the optional time of day; nothing else stores a time.
5. **Source:** each set gets its workout's source; `manual` becomes null.
6. **Set slots:** a set whose exercise is in its workout's routine session gets that slot.
7. **Composites:** exercises with log format `routine` get `is_composite = true` and switch to `bodyweight_reps`, which records the same fields. Sets are unchanged.
8. **Relationship rows:** each `modification` row becomes a `progression` with its ends swapped (B is an easier version of A = A is a progression of B). For alternatives, reverse duplicates are removed, then the smaller id goes first. Rows duplicated by either change are removed.
9. **Duplicates of starters:** your squat → `back_squat`; the hosted check lists any others for you to confirm. Done by a reusable function, `merge_into_starter(own_exercise_id, starter_id)`, so later starter additions can reuse it. `merge_session_type_into_starter` does the same for session types (repoints workouts and routine sessions). The old description and cues are copied into `exercise_notes`. Every set, slot, slot assignment, relationship and rep max pointing at the duplicate is repointed to the starter. The old row stays until D12.

### Step 6: constraints (`…150000_constraints.sql`)

Already in the file:
- `NOT VALID`, then `VALIDATE`, for `set_type`, `actual_rpe` 1–10, `optional_metrics` (an object), and the new FKs on sets and workouts;
- `session_date` set not null;
- the FK to `ref_relation_types` dropped.

Still to change:
- `workout_sessions.session_type_id` set not null.
- The composite FKs `(exercise_id, user_id) → exercises` on `sets` and `exercise_relationships` become plain FKs to `exercises (id)`. The starter-or-own check moves to RLS (step 8).
- `relationship_type` CHECK: `progression`, `alternative`, `component` (no `modification`).
- The smaller-id-first check applies to `alternative` only.
- `position` is set on `component` rows only.

### Step 7: indexes (`…160000_indexes.sql`)

Already in the file: an index for each uncovered FK and for `user_id`, and `(user_id, session_date)`.

Still to change: indexes for the new plain exercise FKs and for `exercise_notes`; `user_id` indexes on the four deep children.

### Step 8: RLS (`…170000_rls.sql`)

Already in the file:
- RLS on every new table;
- `ref_session_types`: read starters and own, write own;
- owner-only policies on programs, cycles and rep maxes;
- stricter `with check` on sets and workouts;
- parent-chain policies for the deep children.

Still to change:
- `exercises` and `exercise_relationships`: read starters and own; insert, update and delete own only. Users can never change a starter.
- `can_use_exercise()`, like `can_use_session_type()`: every reference to an exercise (sets, slots, slot assignments, relationships, rep maxes, notes) must be a starter or the user's own. A starter row may not point at a user's row.
- `exercise_notes` and `profiles`: owner only.
- The plain owner policy (`user_id = (select auth.uid())`) replaces the parent-chain policies on the four deep children, and the `owns_routine_*` helpers are dropped.

### Step 9: functions and views (`…180000_functions_and_views.sql`)

Already in the file:
- `commit_routine_version` writes normalized rows;
- freeze and append-only triggers;
- `log_workout` takes `routine`, `rpe`, `set_type`, `source` and `optional_metrics`;
- `suggest_exercises`;
- views `current_routines`, `current_routine_exercises` (the slot's current exercise from its latest assignment), `current_routine_sessions` and `set_log`.

Still to change:
- **Exercises:** lookups by slug and `suggest_exercises` cover starters as well as own rows; the library views include the user's `exercise_notes`.
- **Time zone:** `user_time_zone()` returns your `profiles.time_zone`, or `America/New_York` with no row; `user_today()` is today's date there. `log_workout` derives `session_date` with it, and `current_routine_exercises` uses `user_today()` instead of `current_date`.
- **Dates:** the views derive `started_on` (earliest linked workout) and `last_used_on` (latest) per version; both are empty until a workout is linked. `routines.started_on` is no longer read.
- **Editing a version:**
  - `commit_routine_version` checks the routine's latest version. If no workout links to it, the new body replaces its sessions and slots in place, keeping its `version_no`. Otherwise it creates a new version.
  - The in-place edit is refused if a prescription points at one of its slots.
  - Older versions are never edited. Slot assignments and prescriptions are not carried over to a new version.
  - The freeze triggers allow exactly the in-place edit.
- **Within a version,** the only change is a slot assignment (progression, modification or alternative). Adding or removing an exercise or a session goes through `commit_routine_version`.
- **Linking (sets are the facts):**
  - drop `keep_workout_routine_session`;
  - add `link_workout(workout_session_id, routine_session_id or null)`, which adds, changes or removes a workout's link, sets the workout's session type to the routine session's, and re-matches its sets to slots by exercise;
  - add `create_routine_from_session(workout_session_id, …)`, which builds a routine session from the logged sets: one slot per exercise, in the order performed, with the workout's session type. It goes into a new routine, or into a new version of an existing routine that copies the other sessions, and links the workout and its sets in the same call;
  - add a trigger that keeps each set's slot inside its workout's routine session;
  - nothing links by date. A workout is linked only when its routine is named.
- **`log_workout`** (decided 2026-12-22) takes two keys instead of `session`:
  - `routine_session`: a session name ("Leg day A"), only with `routine`. The workout's type comes from it.
  - `type`: a session type slug, used when there is no routine session.
  - The agent fills `type` when you name neither: it picks from the exercises (squats → `lower`), helped by the types you used before with the same exercises. No separate rules engine or ML model.
  - When a call has neither key, `log_workout` itself uses `full_body`, so every workout has a type whoever logs it.
- **Relationship view:** `exercise_links` lists each relationship from both ends, so a progression row also reads as a modification of the other exercise. The agent uses it to answer "what's an easier version of X".

### Step 10: destructive (`…190000_destructive.sql`), one go-ahead each

All commented out, each with a read-only check first.

- **D1:** drop `workout_sessions.source`
- **D2:** delete the `manual` source row
- **D3:** drop `plan_version_id`
- **D4:** drop `session_key`
- **D5:** drop `routine_versions.body` (its check shows any `phase` or notes text first); delete `docs/schemas/plan-body.schema.json` with it
- **D6:** drop the stored `routines.started_on` (its check lists the dates)
- **D7:** drop `ref_relation_types`
- **D8:** narrow `reps` to smallint, `duration_s` to integer (rounding fractional seconds) and `version_no` to smallint. It drops and recreates the views. Afterwards, reload PostgREST or run it while nothing is connected, because cached plans fail once.
- **D10 (to rewrite):** delete the `routine` row from `ref_log_formats`, after step 5 has moved its exercises
- **D11 (to rewrite):** `metric_mode` enum → `text` with a CHECK on `required`, `optional`, `none`, for `ref_log_formats.load` and `ref_laterality_types.side_mode`. The `check_metric` parameter becomes `text`, and the enum type is dropped. No data is lost.
- **D12 (new):** delete your exercise rows merged into a starter (their text is already in `exercise_notes`)

### Step 11: dry run

Update `dryrun/` for the changes above and rerun it. New checks:
- starter rows are unchanged after an account deletion;
- a user cannot change a starter;
- a user's set may use a starter exercise but not another user's;
- merged exercises leave no references behind;
- an unused version is edited in place, and a used one is not;
- `link_workout` and `create_routine_from_session` keep sets and slots consistent;
- `log_workout` with neither key stores `full_body`;
- `session_date` and `user_today()` follow a profile's time zone, and New York without one;
- old `modification` rows come out as progressions with their ends swapped.

### Step 12: code, tests and docs (same push as steps 1 to 9)

Commit your 8 modified files first; this step touches the same lines.

- **Agent:**
  - [db.py](../src/workout_agent/db.py): the library adds starters, `is_composite` and notes. `plan()` reads `current_routines` and `current_routine_exercises`. The `log_workout` payload changes `plan` → `routine`, `session` → `routine_session` or `type`, and `workout_id` → `workout_session_id`. `history()` reads `workout_sessions` and `session_date`.
  - [convert.py](../src/workout_agent/convert.py): drop the `started_on` stamping rule. The `routine` log format becomes `is_composite`. The workout keys change.
  - [parse.py](../src/workout_agent/parse.py), [log.py](../src/workout_agent/log.py) and [agent.py](../src/workout_agent/agent.py): the prompt and the `get_plan` tool.
  - Name matching (no schema change): a bare name such as "squat 60x6" resolves first to the exercises in the routine you named or the one you use most, then to your recent sets, and only then asks. With back squat as the only squat in your routine, "squat" means `back_squat`.
  - The prompt picks a session type when you give none (see `log_workout`, step 9). The `get_plan` or history tool returns the types used before with each exercise, as a hint.
  - [conventions.py](../src/workout_agent/conventions.py): the fixed `America/New_York` default gives way to your `profiles.time_zone`.
  - Tools for `link_workout` and `create_routine_from_session` can come later.
- **Tests:** `tests/test_agent.py`, `test_convert.py` and `test_parse.py`. pgTAP 01–09: rewrite `04_plans` and `09_plan_status`, extend `05_ownership`, and add the step 11 checks.
- **Scripts and examples:** `owner_id_for`, `plans`, `commit_plan_version`, `current_plans` and `workouts` are renamed. Library scripts must not re-add starters. Evals: the `plan` and `session` keys.
- **Docs:** README.md, docs/TODO.md (the starter library moves from V3 to v2) and docs/resume.md.
- No generated types exist, so there is nothing to regenerate.

### Step 13: apply locally

1. Move steps 1 to 9 into `supabase/migrations/`.
2. `supabase db reset`, then `supabase test db` and `pytest`.
3. Apply the D-blocks you approve.
4. Generate an ERD from the local schema and diff it against [erd.mmd](erd.mmd).

### Step 14: update erd.mmd

- `exercises` and `exercise_relationships`: a nullable `user_id` (null = starter).
- `user_id` on `routine_versions`, `routine_sessions`, `routine_exercises`, `slot_assignments` and `prescriptions` (every user-owned row).
- `slot_assignments.reason`: progression, modification, alternative.
- `exercise_relationships.relationship_type`: progression, alternative, component (drop modification).
- `workout_sessions.session_type_id`: not null (drop "nullable").
- `ref_session_types.category`: strength, power, cardio, mobility.
- New `exercise_notes` and `profiles` boxes.
- `workout_sessions.performed_at` (timestamptz, nullable): in the database, missing from the ERD.
- Slugs are unique across the starters and each user's own rows, not globally.

### Step 15: hosted, each part with your explicit go-ahead

1. **Back up** (`supabase db dump --data-only`); no backup plan exists yet.
2. **Run the read-only checks:**

   ```sql
   select source, count(*) from workouts group by 1;
   select count(*) filter (where plan_version_id is not null) stamped, count(*) filter (where performed_at is null) no_time, count(*) filter (where session_key is null) no_type, count(*) from workouts;
   select distinct session_key from workouts union select jsonb_object_keys(body->'sessions') from plan_versions;  -- keys to map (Q20)
   select id, body - 'sessions' from plan_versions where body - 'sessions' <> '{}'::jsonb;    -- text D5 would lose
   select slug, started_on from plans;                                                       -- D6
   select relation_type, count(*), count(*) filter (where from_exercise_id > to_exercise_id) from exercise_relations group by 1;
   select count(*) from sets where duration_s <> trunc(duration_s);                          -- D8 rounding
   select slug from exercises where log_format = 'routine';                                  -- composites
   select slug, name, log_format, laterality, description, cues from exercises order by slug; -- duplicates of starters
   ```

3. **Push.**

### Risks to keep in mind

- **Cascade detection:** frozen and append-only rows allow a delete only from a cascade (`pg_trigger_depth() > 1`). A future trigger that deletes routine rows would get through too.
- **Session types:** a slug that doesn't exist is an error in `log_workout`; the agent must pick an existing type or offer to create one.
- **Guessed types:** a type the agent picked (or `full_body` from the backfill) can be wrong. It can be changed later, like any other workout field.
- **`started_on` can move:** relinking an older workout moves a version's derived `started_on`. That is intended, because it follows the sets.
- **Changing your time zone** affects new dates only; stored `session_date`s stay as logged.
