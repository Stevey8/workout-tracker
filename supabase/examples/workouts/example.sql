-- One logged workout, example: the pattern for logging a workout of a plan.
-- For past workouts with no plan, see backfill.sql.
--
-- A workout is identified by its external_id, unique per user: rerunning this file
-- finds the workout and changes nothing. Import from another source the same
-- way, with that source's id as external_id. The workout is stamped with the
-- current version of the plan, and each set follows the load convention.
--
--   npx supabase db query [--remote] -f supabase/examples/workouts/example.sql
do $$
declare
    owner uuid := public.owner_id_for('demo@example.com');
    workout_external_id constant text := 'example-2026-12-14-lower';
    workout_id bigint;
begin
    if exists (select 1 from public.workouts as w
               where w.owner_id = owner and w.external_id = workout_external_id) then
        raise notice 'workout % is already logged', workout_external_id;
        return;
    end if;

    insert into public.workouts (owner_id, plan_version_id, session_key, performed_at, external_id)
    select owner, c.plan_version_id, 'lower', '2026-12-14 18:00-05', workout_external_id
    from public.current_plans as c
    where c.owner_id = owner and c.slug = 'example'
    returning id into workout_id;
    if workout_id is null then
        raise exception 'load supabase/examples/plans/example.sql first';
    end if;

    insert into public.sets (owner_id, workout_id, exercise_id, set_number, side, reps, duration_s, distance_m, load_lb, load_type, notes)
    select owner, workout_id, e.id, v.set_number, v.side, v.reps, v.duration_s, v.distance_m, v.load_lb, v.load_type, v.notes
    from (values
        -- exercise, set, side, reps, duration_s, distance_m, load_lb, load_type, notes
        ('back_squat', 1, null, 5, null, null, 185, 'barbell', null),
        ('back_squat', 2, null, 5, null, null, 185, 'barbell', null),
        ('romanian_deadlift', 1, null, 8, null, null, 135, 'barbell', null),
        ('split_squat', 1, 'left', 8, null, null, 50, 'dumbbell_pair', null),
        ('split_squat', 1, 'right', 8, null, null, 50, 'dumbbell_pair', null),
        ('farmers_walk', 1, null, null, 40, 30, 140, 'dumbbell_pair', null)
    ) as v (exercise, set_number, side, reps, duration_s, distance_m, load_lb, load_type, notes)
    -- A left join, so an exercise missing from the library fails instead of losing its sets.
    left join public.exercises as e on e.owner_id = owner and e.slug = v.exercise;

    raise notice 'logged workout % (id %)', workout_external_id, workout_id;
end;
$$;
