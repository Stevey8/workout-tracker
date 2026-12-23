-- Exercise library, example: the user's own exercises, one for each log format.
--
-- Starter exercises (back_squat, bench_press, deadlift, ...) are shared by every
-- user and need no row here: a routine or a workout can use them as they are. A
-- slug here cannot repeat a starter's slug.
--
-- Declarative and safe to rerun: this file is the source of truth for these
-- exercises. Each run inserts new ones and updates changed ones, matched by slug.
-- Rows that already match are left alone, so their updated_at does not move.
-- Removing an exercise from this file does not delete it from the database.
-- The rows belong to the user whose email is in user_id_for() below.
--
-- One row per exercise, each ending with a comma, above the last row:
--   slug         lowercase letters, digits and _ (permanent once sets exist)
--   name         display name, editable any time
--   log format   weight_reps | bodyweight_reps | carry | hold | cardio
--   laterality   bilateral | per_side | alternate_side
--   composite    true for a fixed sequence of parts logged as one exercise
--
--   npx supabase db query [--remote] -f supabase/examples/library/example.sql
insert into public.exercises (user_id, slug, name, log_format, laterality, is_composite)
select person.id, v.slug, v.name, v.log_format, v.laterality, v.is_composite
from (values
    -- slug, name, log format, laterality, composite
    ('romanian_deadlift', 'Romanian Deadlift', 'weight_reps', 'bilateral', false),
    ('split_squat', 'Split Squat', 'weight_reps', 'per_side', false),
    ('pull_up', 'Pull-Up', 'bodyweight_reps', 'bilateral', false),
    ('dead_bug', 'Dead Bug', 'bodyweight_reps', 'alternate_side', false),
    ('farmers_walk', 'Farmer''s Walk', 'carry', 'bilateral', false),
    ('side_plank', 'Side Plank', 'hold', 'per_side', false),
    ('row_erg', 'Rowing Machine', 'cardio', 'bilateral', false),
    ('wrist_circuit', 'Wrist Circuit', 'bodyweight_reps', 'per_side', true),
    (null, null, null, null, null)  -- keeps the file runnable while empty; leave it last
) as v (slug, name, log_format, laterality, is_composite)
cross join (select public.user_id_for('demo@example.com') as id) as person
where v.slug is not null
on conflict (user_id, slug) do update set
    name = excluded.name,
    log_format = excluded.log_format,
    laterality = excluded.laterality,
    is_composite = excluded.is_composite
where (exercises.name, exercises.log_format, exercises.laterality, exercises.is_composite)
    is distinct from
    (excluded.name, excluded.log_format, excluded.laterality, excluded.is_composite);
