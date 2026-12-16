-- Exercise library: spinal hygiene and leg conditioning.
--
-- Declarative and safe to rerun: this file is the source of truth for these
-- exercises. Each run inserts new ones and updates changed ones, matched by slug.
-- Rows that already match are left alone, so their updated_at does not move.
-- Removing an exercise from this file does not delete it from the database.
-- Each exercise lives in one library file; any session can still use it.
--
-- One row per exercise, each ending with a comma, above the last row:
--   slug        lowercase letters, digits and _ (permanent once sets exist)
--   name        display name, editable any time
--   log format  weight_reps | bodyweight_reps | carry | hold | cardio
--   laterality  bilateral | per_side | alternate_side
--
--   npx supabase db query [--remote] -f supabase/scripts/library/spine_leg_conditioning.sql
insert into public.exercises (slug, name, log_format, laterality)
select v.slug, v.name, v.log_format, v.laterality
from (values
    -- slug, name, log format, laterality
    -- ('example_slug', 'Example Name', 'weight_reps', 'bilateral'),
    (null, null, null, null)  -- keeps the file runnable while empty; leave it last
) as v (slug, name, log_format, laterality)
where v.slug is not null
on conflict (slug) do update set
    name = excluded.name,
    log_format = excluded.log_format,
    laterality = excluded.laterality
where (exercises.name, exercises.log_format, exercises.laterality)
    is distinct from
    (excluded.name, excluded.log_format, excluded.laterality);
