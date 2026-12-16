# TODO

Deferred from v1.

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
  score columns.
- **Log format changes:** changing an exercise's log format does not recheck
  its existing sets.

## v2: pre-workout brief

Left out of v1: briefs would only have held empty targets, as there is no
prescription logic yet. Adding them later loses nothing.

- **`brief_items`:** one row per exercise of a workout, with its targets: sets,
  reps, duration, distance, `load_lb` and `load_type` (same load convention as
  `sets`), plus `prescription_source` and notes. Stored, so targets can later be
  compared with what was done.
- **`start_workout` or `create_brief(plan_slug, session_key, scheduled_for)`:**
  creates a workout stamped with the current plan version, and its brief items
  from the session, refusing a session that is not in that version.
- **Last log view:** for each exercise, the sets of the latest workout that
  logged it. A Python or SQL script can combine it with the current session to
  build the brief. Open details:
  - Match on the exercise only, or also on `load_type`?
  - Fall back to an alternative or a progression when the exercise was never
    logged?
  - A workout's day is `performed_at`, else `scheduled_for`, else `created_at`.
    `performed_at` becomes a date in the database's time zone (UTC on
    Supabase), so a late-evening workout can land on the next day.
- **Prescription:** the source and logic that fill the targets.
- **Validate brief items against log formats.**

## Plans

- **Plan-specific swaps:** alternatives valid in one phase only, as a plan body
  field, if global alternatives are not enough.
- **Progress views:** top load, volume and reps over time per exercise, as the
  old `v_progress` did.

## Input and integrations

- **Input parsing:** translate shorthand into the unified load form. For example,
  "squat 60" is 60 lb per side on a 45 lb bar, so barbell 165; "bulgarian squat
  30" is 30 lb dumbbells per hand, so dumbbell_pair 60; "4 lengths" is a distance
  if the length is known. Needs per-exercise defaults such as bar weight and the
  implied `load_type`.
- **Apple Health / Apple Watch import** into `workouts` (`source` apple_health,
  `external_id` for dedupe), with one cardio set.
- **Backfill** of older logs, **Notion sync**, **Claude integration**.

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
