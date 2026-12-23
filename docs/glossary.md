# Glossary

The words this project uses, and how they fit together. What each column holds
is in the database itself, as comments: hover over a table or column in the
Supabase Table Editor. Every table and column is in [erd.mmd](erd.mmd).

```
exercise library  ->  routine  ->  workout session  ->  sets
                       │
program -> cycles -> prescriptions (planned doses, not used yet)
```

Two words to keep apart: a **routine** is what you plan to do, and a **workout
session** is what you did. A **program** would sit above routines and say how
hard to train each week; it is not used yet.

## Exercises

| Term | Meaning |
| --- | --- |
| **exercise** | One specific movement, such as `back_squat`. The equipment is recorded on each set, so one exercise covers barbell and dumbbell versions. |
| **starter** | A row with no owner (`user_id` empty), shared by every user and read-only to them: 9 exercises, 16 session types and their links. Changed only by a migration. |
| **own exercise** | One a user added. Only they can see it. Its slug cannot repeat a starter's. |
| **slug** | The permanent lowercase name, such as `b_splitsquat`. Scripts and the agent use slugs, never ids. |
| **name** | The display name. Change it any time. |
| **log format** | What a set of the exercise records: `weight_reps`, `bodyweight_reps`, `carry` (time or distance, with a load), `hold` (time) or `cardio` (time or distance, no load). |
| **laterality** | How it uses the sides: `bilateral` (both together), `per_side` (each side on its own, one row per side), `alternate_side` (sides alternate in a set; reps are the total). |
| **composite** (`is_composite`) | A fixed sequence of parts logged as one exercise, such as forearm six ways. Its reps are rounds. Not to be confused with a routine. |
| **exercise notes** | A user's own notes and cues on any exercise, starters included. |
| **relationship** | A link between two exercises: `progression` (easier to harder), `alternative` (either can replace the other) or `component` (a part of a composite). |
| **modification** | A progression read backwards: the easier version. Not stored on its own; the `exercise_links` view shows it. |

## Routines: what you plan to do

| Term | Meaning |
| --- | --- |
| **routine** | A training template, such as `base`. Has a permanent slug and a display name. |
| **version** | A numbered snapshot of a routine. Edited in place until a workout follows it; after that, a change adds a new version, so past workouts keep what they followed. |
| **routine session** | One day of a routine, such as `leg` or `arm_care`. Has a session type. |
| **slot** | One exercise position in a routine session, in a suggested order (`routine_exercises`). Sets of a workout that follows the session fill its slots. |
| **slot assignment** | A swap of a slot's exercise from a date on, without a new version. Not used yet. |
| **current routine** | A routine's latest version (`current_routines`). Its start and last-used dates come from the workouts that follow it. |

## Workouts: what you did

| Term | Meaning |
| --- | --- |
| **workout session** | One workout: its date, its session type and, if any, the routine session it followed. The link can be added or changed later (`link_workout`). |
| **session type** | What kind of workout: `lower`, `upper`, `core`, `plyo`, `run`, `mobility_stretch`, ... Every workout has one; `full_body` when none is given. A user can add their own. |
| **session date** | A workout's date in the user's time zone. |
| **set** | One set performed. A `per_side` set is two rows, left and right, with the same set number. |
| **total load** (`load_lb`) | The weight in pounds, counted in full: the bar included, both dumbbells of a pair. Negative means assistance. |
| **load type** | The equipment that carried the load, such as `barbell` or `dumbbell_pair`. A load type with no weight means the weight is not known. |
| **set type** | `warmup`, `working`, `drop`, `amrap` (as many reps as possible) or `test`. Optional. |
| **RPE** | Rate of perceived exertion, 1 to 10: how hard a set felt. |
| **source** | Where a set came from when not typed by hand, such as `apple_health`. |

## Programs: planned training (placeholders)

The tables exist so the schema will not need to change later. Nothing writes them yet.

| Term | Meaning |
| --- | --- |
| **program** | A long-term plan that groups cycles. |
| **cycle** | A block of time in a program, at one of three levels: **macro** (months), **meso** (a few weeks), **micro** (usually one week). |
| **prescription** | The planned dose of one slot in one microcycle: target sets, reps, load and intensity. |
| **intensity** | How hard a prescription asks for: `rpe`, `rir` (reps in reserve: reps left before failure) or `pct_1rm` (percent of one-rep max). |
| **rep max record** | A best lift kept over time, such as a one-rep max, for percent-based targets. Never edited, only added. |

## Settings and the agent

| Term | Meaning |
| --- | --- |
| **profile** | A user's settings in the database. For now, the time zone; New York when not set. |
| **conventions** | How a user writes their logs, in `conventions.json` (a local file, not the database): default sets, per side or total weights, bar weights, usual equipment, nicknames. |
| **notes** | Workout notes as written, with shorthand such as `60x6`. The agent turns them into sets and shows a table before saving. |
