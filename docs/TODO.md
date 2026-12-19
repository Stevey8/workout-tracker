# TODO

## V2: a logging system Claude can read

The database is the source of truth for training history. After each workout,
Claude (or I) can see what I did last week and work out progression or changes
from there. No frontend in V2.

**Done when:** Claude can answer "what did I do last leg day, and what should I do
this week?" from the database alone, and a workout gets logged without writing
SQL by hand.

### V2 scope

1. [Agent access](#1-agent-access): Claude can reach the database safely.
2. [Query views](#2-query-views): last time per exercise, week over week, progress.
3. [Logging path](#3-logging-path) (side quest): log a workout in one call, from
   shorthand.
4. [Pre-workout brief](#4-pre-workout-brief) (side quest): today's session next
   to last time's sets.
5. [ML and deep learning](#5-ml-and-deep-learning): the preferred path once the
   data is ready.

Out of scope: frontend, public sign-ups, integrations (see Future Work).

### V2 details

#### 1. Agent access

([scope](#v2-scope))

- How Claude connects is still open: signed in as me through Supabase Auth (RLS
  applies as is), a dedicated read-only role, or an MCP server.
- Start read-only. Writes, when added, go through functions such as
  `log_workout` (item 3), never direct table access.
- Never give the agent the service role key.

#### 2. Query views

([scope](#v2-scope))

- **Last log:** for each exercise, the sets of the latest workout that logged it.
- **Week over week:** a session's sets this week next to the previous time.
- **Progress:** top load, volume and reps over time per exercise.
- A workout's day is `performed_at`, else `scheduled_for`, else `created_at`.
  `performed_at` becomes a date in UTC on Supabase, so a late-evening workout
  can land on the next day.
- New migration, `security_invoker` views, with pgTAP tests.

#### 3. Logging path

([scope](#v2-scope))

- **`log_workout`:** done. Standard values in, all or nothing.
- **Conventions per user:** how someone writes logs (default sets, bar weight, per
  hand or total, usual equipment per exercise) is data that belongs to the user.
  The agent proposes a rule when it sees a pattern, the user confirms it, and the
  parser follows it. The log itself only ever holds standard values.
- **Goals:** "progress to 60x7" is free text in the workout notes for now.
- **Shorthand parsing:** translate notes into the unified load form. For
  example, "squat 60" is 60 lb per side on a 45 lb bar, so barbell 165;
  "bulgarian squat 30" is 30 lb dumbbells per hand, so dumbbell_pair 60;
  "4 lengths" is a distance if the length is known. Needs per-exercise defaults
  such as bar weight and the implied `load_type`. Claude can do the parsing and
  call `log_workout`.
- **Before the backfill:** build this first, then use my past logs as its test data.

#### 4. Pre-workout brief

([scope](#v2-scope))

- **`start_workout(plan_slug, session_key, scheduled_for)`:** creates a workout
  stamped with the current plan version, refusing a session that is not in it.
- **Brief:** the session's exercises with last time's sets (from the last log
  view). No automatic targets yet.
- Open: match on the exercise only, or also on `load_type`? Fall back to an
  alternative when an exercise was never logged?
- Later: stored `brief_items` with targets and a `prescription_source`, so
  targets can be compared with what was done, once progression rules are
  written down.

#### 5. ML and deep learning

([scope](#v2-scope))

- Once the data is ready, ML and deep learning are a preferred path (my role is
  in data science). Ideas so far are under Exercises below.

---

# Deferred from v1

## Metrics and loads

- **RPE:** `rpe` on `sets`, and a target RPE in the v2 brief.
- **Secondary load:** for now free text in `notes`, such as the plate of a waiter
  walk. If it needs tracking, add `secondary_load_lb` and `secondary_load_type`
  columns and a secondary rule in `ref_log_formats`.
- **New metrics and log formats:** such as plyo jump height or throw velocity. Each
  new metric is a nullable column on `sets`, a mode column on `ref_log_formats`,
  one check in `check_set_against_log_format()` and new test cases.
- **Cardio intensity:** heart rate, pace, power, incline, resistance level.

## Exercises

- **Exercise fields:** primary and secondary muscle groups, default `load_type`.
- **Variations:** add `variation` to `relation_type`.
- **Symmetric alternatives:** if one-way alternative rows get tedious, store each
  pair once (`from_exercise_id < to_exercise_id`) and add an
  `exercise_alternatives` view that reads both directions.
- **ML:** exercise clustering and cosine similarity for alternatives and
  recommendations. Write suggestions into `exercise_relations` with source and
  score columns. Embeddings (`pgvector`) belong here, to suggest alternatives,
  progressions and modifications.
- **Nicknames:** a table of names such as "rdl" for an exercise, when
  `suggest_exercises()` (spelling only) keeps missing the same ones.
- **Log format changes:** changing an exercise's log format or laterality does not
  recheck its existing sets.

## Plans

- **Plans for past workouts:** backfilled workouts have no plan version. If one is
  ever needed, infer it in a query from the logs, never write it as a real version.
- **Plan-specific swaps:** alternatives valid in one phase only, as a plan body
  field, if global alternatives are not enough.

## Input and integrations

- **Apple Health / Apple Watch import** into `workouts` (`source` apple_health,
  `external_id` for dedupe), with one cardio set.
- **Notion sync.**

## Tooling

- **CI:** run `supabase test db` in GitHub Actions (for example with
  `supabase/setup-cli`). There is no CI workflow at the moment.


---
# Future Work (Do Later)

## Database

### for users
- add a profile table for each user (`public.profiles`) with one row per user keyed by their auth id
  - include content like 
    - preference (lb vs kg) *NOTE: for plate conversion, keep a conversion table like 20kg <-> 45lbs,
    instead of direct conversion, since no one would have an exact 20.4117kg plate 
- shared exercise catalog, if users should start from a pre-compiled library:
  allow `owner_id` null for catalog exercises every user can read, and add
  `based_on_exercise_id` for a user's copy of one (also the start of handling
  duplicates)
- roles: an in-app admin role (a `role` column or a custom claim), only if an
  app needs one; the project owner already has full access through Supabase

### for security
- `private` schema: move internal functions (`check_metric`, `owner_id_for`) into
  a schema the API does not expose, instead of revoking their execute grants

## App

- frontend: Streamlit first, with sign-in through Supabase Auth
- before taking sign-ups: turn them on with email confirmation, rate limits and
  a privacy note (keep them off on the hosted project until then)
