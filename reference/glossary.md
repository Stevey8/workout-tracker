# Glossary

There are five subject areas: exercise & reference, actual workout, routine planning, program planning, and user & settings.

| # | Area | In short |
|---|------|----------|
| 1 | Exercise & Reference | the exercise library and lookups |
| 2 | Actual Workout | what you did |
| 3 | Routine Planning | a flexible plan |
| 4 | Program Planning | a detailed, cycle-based plan |
| 5 | User & Settings | you and your preferences |

Every table has `id` (its key) and `created_at`, except the fixed lookup lists, which have no `created_at` and are mostly keyed by their value (e.g., `barbell`). Every row that belongs to a user has `user_id`. Tables whose rows can be edited also have `updated_at`. These are not repeated below.

### Routine vs program

- **Routine**: A set of workout sessions repeated on a regular basis, say weekly. Each session lists only its exercises, with no prescription or load.
- **Program**: A macrocycle broken into mesocycles, then microcycles. A microcycle is like a routine with a prescription (sets, reps, load and intensity) for every exercise.

---

## 1. Exercise & Reference

Shared tables that contain common information, for example, exercise library or workout session types.

### `exercises`

The exercise library: every exercise you can log or plan.

Fields:

- `user_id`: who the exercise belongs to. Null for a starter exercise, shared by every user and read-only (e.g., `back_squat`, `bench_press`, `deadlift`). Exercises you add yourself are yours only.
- `slug`: the permanent name, in lowercase letters, digits and `_` (e.g., `b_splitsquat` for Bulgarian Split Squat). Scripts and the agent refer to exercises by slug.
- `name`: the display name (e.g., `Bulgarian Split Squat`). Can be changed any time.
- `log_format`: what a set of this exercise records (from `ref_log_formats`):
    - `weight_reps`: reps, with a load (e.g., back squat).
    - `bodyweight_reps`: reps, with an optional load (e.g., pull-up, weighted or not).
    - `carry`: time and/or distance, with a load (e.g., farmer's walk).
    - `hold`: time, with an optional load (e.g., plank).
    - `cardio`: time and/or distance, no load (e.g., run).
- `laterality`: how the exercise uses the sides of the body (from `ref_laterality_types`):
    - `bilateral`: both sides work together, such as a back squat. One row per set.
    - `per_side`: each side is worked on its own. Each side gets its own row in `sets`, sharing the set number. For example, set 1 of a backward lunge is two rows: one `left`, one `right`.
    - `alternate_side`: the sides alternate within a set. Record the reps of the whole set. For example, a 6-rep lateral lunge is L-R-L-R-L-R in one set.
- `is_composite`: `true` if the exercise is a bundle of several parts that are usually done together, recorded as one exercise. For example, Forearm Six Ways covers wrist flexion, wrist extension, pronation, supination, radial deviation and ulnar deviation, and is logged as one entry. A rep of it means one full pass through all its parts.
- `description`: how the exercise is done. Starters have a standard one.
- `cues`: coaching cues. Starters have standard ones; you add your own notes and cues in `exercise_notes`.

### `exercise_notes`

Your own notes and cues on any exercise, starters included. One row per exercise you've written about. Starter exercises stay read-only; your notes sit on top of them.

### `exercise_relationships` (Work In Progress)

Concepts. Links between two exercises:

- `progression`: from easier to harder. Read backwards, it's a modification.
- `alternative`: either one can replace the other.
- `component`: a part of a composite exercise.

### `ref_session_types`

The types a workout or routine session can have. There are 16 starter types, and you can add your own.

| Session type | Category |
| --- | --- |
| `lower` | strength |
| `upper` | strength |
| `chest` | strength |
| `back` | strength |
| `shoulder` | strength |
| `arm` | strength |
| `core` | strength |
| `full_body` | strength |
| `plyo` | power |
| `sprint` | power |
| `run` | cardio |
| `bike` | cardio |
| `swim` | cardio |
| `stretch` | mobility |
| `mobility_stretch` | mobility |
| `yoga` | mobility |

### `ref_load_types`

The equipment that carries a set's load.

- `band`
- `barbell`
- `cable`
- `dumbbell_pair`
- `dumbbell_single`
- `ez_bar`
- `kettlebell_pair`
- `kettlebell_single`
- `machine`
- `medicine_ball`
- `plate`
- `trap_bar`
- `weighted_vest_or_belt`

---

## 2. Actual Workout

The workouts you log. A set is the smallest unit. A workout session contains all the sets done in that session.

### `workout_sessions`

Each row is one logged workout, made up of `sets`.

Fields:

- `session_type_id`: the type of session (see `ref_session_types` above). Required: a session always has a type; if it's unclear, `full_body` is used.
- `routine_session_id`: the routine session this workout followed (see Routine Planning below). Optional: Null if the workout does not follow a routine.
- `microcycle_id`: the microcycle this workout belongs to (see Program Planning below). Optional: Null if the workout does not follow a microcycle.
- `session_date`: the date the workout was done, in the user's time zone. Required.
- `performed_at`: when the workout started, as a date and time. Optional, since it's not always easy to note the time during a workout.
- `external_id`: a key that identifies the workout, so logging or importing it again updates it instead of adding a duplicate. Unique per user. The agent builds it from the date and session, such as `2026-12-14-leg`; a second workout of the same kind that day gets `-2` (`2026-12-16-run-2`), then `-3`, etc. An import uses the other app's own id. Optional.
- `notes`: anything written about the workout as a whole. For example, write `back_squat: progress to 60x7` to quickly jot down the progression goal for the next leg day.

### `sets`

The fact table: the most granular data, one row per set performed.

Fields:

- `workout_session_id`: the workout session this set belongs to.
- `exercise_id`: the exercise performed.
- `set_number`: counts the sets of this exercise in the workout: 1, 2, 3, ...
- `side`: for those `per_side` exercises done one side at a time. Each side is its own row, and both share the set number. Null for the others.
    - `left`
    - `right`
- `set_type`:
    - `warmup`
    - `working` (the default)
    - `drop`
    - `amrap` (as many reps as possible)
    - `test`
- `reps`: the number of reps per set.
    - Echoing what has been described above: for an `alternate_side` exercise, count the total reps in that set, instead of reps done each side.
- `duration_s`: how long the set lasted, in seconds, for holds, carries and cardio.
- `distance_m`: how far, in meters, for carries and cardio.
- `load_lb`: the total weight in pounds, all accessories (e.g., bars) and both sides included. For example:
    - A back squat on a 45 lb bar with 45 lb plates per side -> record as 135
    - A split squat with 45 lb DBs per side -> record as 90
    - A machine-assisted pull-up with 50 lb on the machine -> record as -50 since it's essentially a pull-up done on your body weight minus 50 lb supported by the machine.
    - Null when there is no added weight (e.g., body weight exercises).
- `load_type`: the equipment that carried the load (see `ref_load_types` above). A load type with no `load_lb` means the weight was not recorded.
- `actual_rpe`: how hard the set felt, 1 to 10 (rate of perceived exertion). This field is optional since not everyone records RPE.
- `source_id`: where the set came from, such as Apple Health. Null means typed in by hand.
- `optional_metrics`: rarely used details, such as tempo or rest time.
- `notes`: anything written about this one set.

Which of `reps`, `duration_s` and `distance_m` a set needs, and whether it needs a `load_type`, depends on the exercise's `log_format` (see `exercises` above). The database checks it.

### `rep_max_records`

Your best lifts over time, such as a one-rep max, each optionally linked to the set it came from. Rows are only ever added, never edited. Program planning uses them for percent-based targets.

---

## 3. Routine Planning

A routine is designed to be flexible: a plan that guides you, not a rigorous, line-by-line prescription. More flexibility means more freedom, which helps you stay motivated and stick to your routine while still being able to keep track of what you do over time.

### `routines`

A routine you follow, such as `base`. It has a permanent slug and a display name; its content lives in its versions.

### `routine_versions`

Numbered snapshots of a routine. A version is edited in place until a workout follows it. After that, a change creates a new version, so past workouts keep the plan they followed.

### `routine_sessions`

The sessions included in a routine version, named however you like, for example: "leg day", "upper body", "plyo", "core", "post-bullpen arm care", etc. Each one has a session type (see `ref_session_types` above). When you perform a workout in the routine, its workout session points to the routine session here.

### `routine_exercises`

A number of exercises done in each of those routine sessions. The order of exercises does not need to be specified.

### `routine_schedules`

Each row is one period of a routine, such as a week or a 3-day block, with the sessions you plan to do in it. 

Fields:

- `routine_id`: the routine being planned.
- `starts_on`: the first day of the period.
- `ends_on`: the last day of the period. Periods of the same routine cannot overlap; periods of different routines can (see the examples below).
- `plan`: the plan, as JSON of any shape. Each session is named as `{"session": "<name>"}`, and the name must be a session of the routine's current version when the plan is saved. Everything else is up to you. For example:
    - a week with fixed days: `{"mon": [{"session": "leg"}], "wed": [{"session": "run", "time": "am"}, {"session": "run", "time": "pm"}]}`
    - a 3-day cycle: `{"days": [[{"session": "leg"}], [{"session": "upper"}], [{"session": "plyo"}]]}`
    - a checklist: `{"targets": [{"session": "run", "times": 3}, {"session": "swim", "times": 1}]}`
- `notes`: anything about this period, such as a trip or a deload.

**Table examples**

A is a routine done alone, B one done with friends:

| id | routine | starts_on | ends_on | plan |
|---|---|---|---|---|
| 1 | A | 2027-01-01 | 2027-01-07 | `{"mon": [{"session": "leg"}], "tue": [{"session": "upper"}], "wed": [{"session": "run"}, {"session": "run"}]}` |
| 2 | A | 2027-01-08 | 2027-01-14 | the same week, with run moved to Thursday |
| 3 | B | 2027-01-01 | 2027-01-10 | `{"targets": [{"session": "yoga", "times": 2}]}` |

- Rows 1 and 2: periods of A follow each other and never overlap.
- Row 3: B overlaps both of A's periods, which is allowed because it's a different routine.
- Not allowed: another A row for Jan 5 to 11, since it overlaps rows 1 and 2. The save fails and names the period it clashes with.

---

## 4. Program Planning (Work in Progress)

A program is for an athlete and their trainer working toward specific outcomes. Each cycle usually has its own goal, such as hypertrophy, strength or power, as is common in periodized training, and every exercise is prescribed using evidence-based practice to maximize gains. Because the plan is detailed, you can compare what was prescribed with what was actually done.

<!-- ### `programs`

(TBD)

### `cycles`

(TBD)

### `prescriptions`

(TBD) -->

---

## 5. User & Settings (Work in Progress)

<!-- ### `profiles`

(TBD) -->
