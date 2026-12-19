-- Exercise library, example: one exercise for each log format.
--
-- Declarative and safe to rerun: this file is the source of truth for these
-- exercises. Each run inserts new ones and updates changed ones, matched by slug.
-- Rows that already match are left alone, so their updated_at does not move.
-- Removing an exercise from this file does not delete it from the database.
-- The rows belong to the user whose email is in owner_id_for() below.
--
-- One row per exercise, each ending with a comma, above the last row:
--   slug        lowercase letters, digits and _ (permanent once sets exist)
--   name        display name, editable any time
--   log format  weight_reps | bodyweight_reps | carry | hold | cardio | routine
--   laterality  bilateral | per_side | alternate_side
--
--   npx supabase db query [--remote] -f supabase/examples/library/example.sql
insert into public.exercises (owner_id, slug, name, log_format, laterality)
select owner.id, v.slug, v.name, v.log_format, v.laterality
from (values
    -- slug, name, log format, laterality
    ('back_squat', 'Back Squat', 'weight_reps', 'bilateral'),
    ('romanian_deadlift', 'Romanian Deadlift', 'weight_reps', 'bilateral'),
    ('split_squat', 'Split Squat', 'weight_reps', 'per_side'),
    ('bench_press', 'Bench Press', 'weight_reps', 'bilateral'),
    ('pull_up', 'Pull-Up', 'bodyweight_reps', 'bilateral'),
    ('dead_bug', 'Dead Bug', 'bodyweight_reps', 'alternate_side'),
    ('farmers_walk', 'Farmer''s Walk', 'carry', 'bilateral'),
    ('side_plank', 'Side Plank', 'hold', 'per_side'),
    ('row_erg', 'Rowing Machine', 'cardio', 'bilateral'),
    (null, null, null, null)  -- keeps the file runnable while empty; leave it last
) as v (slug, name, log_format, laterality)
cross join (select public.owner_id_for('demo@example.com') as id) as owner
where v.slug is not null
on conflict (owner_id, slug) do update set
    name = excluded.name,
    log_format = excluded.log_format,
    laterality = excluded.laterality
where (exercises.name, exercises.log_format, exercises.laterality)
    is distinct from
    (excluded.name, excluded.log_format, excluded.laterality);
