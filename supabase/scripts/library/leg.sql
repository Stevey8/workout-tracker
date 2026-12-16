-- Exercise library: leg exercises.
--
-- Declarative and safe to rerun: this file is the source of truth for these
-- exercises. Each run inserts new ones and updates changed ones, matched by slug.
-- Rows that already match are left alone, so their updated_at does not move.
-- Removing an exercise from this file does not delete it from the database.
--
--   npx supabase db query [--remote] -f supabase/scripts/library/leg.sql
insert into public.exercises (slug, name, log_format, laterality)
values
    -- slug, name, log format, laterality
    ('squat', 'Squat', 'weight_reps', 'bilateral'),
    ('slrdl_db', 'Single-Leg Romanian Deadlift with DB', 'weight_reps', 'per_side'),
    ('legcurl_eccentric_sl', 'Seated Leg Curl, Eccentric Focus, Single Leg', 'weight_reps', 'alternate_side'),
    ('b_splitsquat', 'Bulgarian Split Squat', 'weight_reps', 'per_side'),
    ('lat_lunge', 'Lateral Lunge', 'weight_reps', 'alternate_side')
on conflict (slug) do update set
    name = excluded.name,
    log_format = excluded.log_format,
    laterality = excluded.laterality
where (exercises.name, exercises.log_format, exercises.laterality)
    is distinct from
    (excluded.name, excluded.log_format, excluded.laterality);
