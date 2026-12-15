# TODO

Deferred from v1.

## Metrics and loads

- **RPE:** `target_rpe` on `brief_items` and `rpe` on `sets`.
- **Secondary load:** for now free text in `notes`, such as the plate of a waiter
  walk. If it needs tracking, add `secondary_load_lb` and `secondary_load_type`
  columns and a secondary rule in `tracking_profiles`.
- **New metrics and profiles:** such as plyo jump height or throw velocity. Each
  new metric is a nullable column on `sets`, a mode column on `tracking_profiles`,
  one check in `check_set_against_profile()` and new test cases.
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
- **Profile changes:** changing an exercise's tracking profile does not recheck
  its existing sets.

## Plans and briefs

- **Plan-specific swaps:** alternatives valid in one phase only, as a plan body
  field, if global alternatives are not enough.
- **Prescription:** the source and logic that fill the targets of `brief_items`.
- **Validate `brief_items` against tracking profiles.**
- **Last log in `brief_view`:** settle the open details.
  - It matches on the exercise only. Should it also match `load_type`, such as
    barbell against dumbbell?
  - Should it fall back to an alternative or a progression when the exercise
    was never logged?
  - A workout's day is `performed_at`, else `scheduled_for`, else `created_at`.
    `performed_at` is converted to a date in the database's time zone (UTC on
    Supabase), so a late-evening workout can land on the next day.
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
