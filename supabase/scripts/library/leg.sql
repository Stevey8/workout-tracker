-- Exercise library: leg exercises.
--
-- Declarative and safe to rerun: this file is the source of truth for these
-- exercises. Each run inserts new ones and updates changed ones, matched by slug.
-- Rows that already match are left alone, so their updated_at does not move.
-- Removing an exercise from this file does not delete it from the database.
--
--   npx supabase db query [--remote] -f supabase/scripts/library/leg.sql
insert into public.exercises (slug, name, description, tracking_profile_id, laterality)
select v.slug, v.name, v.description, p.id, v.laterality
from (values
    -- slug, name, description, tracking profile, laterality
    ('squat', 'Squat', null, 'weight_reps', 'bilateral'),
    ('single_leg_rdl', 'Single-Leg Romanian Deadlift', null, 'weight_reps', 'per_side'),
    ('seated_leg_curl_single_leg_eccentric', 'Seated Leg Curl, Single-Leg Eccentric',
        'Both legs bring the pad down, one leg lowers it, alternating, for the eccentric.',
        'weight_reps', 'alternate_side'),
    ('bulgarian_split_squat', 'Bulgarian Split Squat', null, 'weight_reps', 'per_side'),
    ('lateral_lunge', 'Lateral Lunge', null, 'weight_reps', 'alternate_side')
) as v (slug, name, description, profile, laterality)
inner join public.ref_tracking_profiles as p on p.slug = v.profile
on conflict (slug) do update set
    name = excluded.name,
    description = excluded.description,
    tracking_profile_id = excluded.tracking_profile_id,
    laterality = excluded.laterality
where (exercises.name, exercises.description, exercises.tracking_profile_id, exercises.laterality)
    is distinct from
    (excluded.name, excluded.description, excluded.tracking_profile_id, excluded.laterality);
