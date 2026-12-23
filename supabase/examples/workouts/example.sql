-- One logged workout, example: the pattern for logging a workout that follows a
-- routine session. For past workouts with no routine, see backfill.sql.
--
-- A workout is identified by its external_id, unique per user: rerunning this file
-- finds the workout and changes nothing. Import from another source the same
-- way, with that source's id as external_id. The workout follows the "lower"
-- session of the current version of the routine, and takes that session's type;
-- each set is matched to the session's slot for its exercise. Each set follows
-- the load convention. The log_workout function does all this from JSON.
--
--   npx supabase db query [--remote] -f supabase/examples/workouts/example.sql
do $$
declare
    person uuid := public.user_id_for('demo@example.com');
    workout_external_id constant text := 'example-2026-12-14-lower';
    performed constant timestamptz := '2026-12-14 18:00-05';
    workout_session_id bigint;
    routine_session_id bigint;
    day date;
begin
    if exists (select 1 from public.workout_sessions as w
               where w.user_id = person and w.external_id = workout_external_id) then
        raise notice 'workout % is already logged', workout_external_id;
        return;
    end if;

    insert into public.workout_sessions
        (user_id, routine_session_id, session_type_id, performed_at, session_date, external_id)
    select person, s.id, s.session_type_id, performed,
        (performed at time zone public.user_time_zone(person))::date, workout_external_id
    from public.current_routines as c
    inner join public.routine_sessions as s on s.routine_version_id = c.routine_version_id and s.name = 'lower'
    where c.user_id = person and c.slug = 'example'
    returning id, workout_sessions.routine_session_id, session_date into workout_session_id, routine_session_id, day;
    if workout_session_id is null then
        raise exception 'load supabase/examples/routines/example.sql first';
    end if;

    -- slot_for finds the session's slot for each exercise: none for an extra exercise.
    insert into public.sets (user_id, workout_session_id, routine_exercise_id, exercise_id, set_number, side, reps, duration_s, distance_m, load_lb, load_type, notes)
    select person, workout_session_id, public.slot_for(routine_session_id, e.id, day), e.id, v.set_number, v.side, v.reps, v.duration_s, v.distance_m, v.load_lb, v.load_type, v.notes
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
    left join public.exercises as e on (e.user_id = person or e.user_id is null) and e.slug = v.exercise;

    raise notice 'logged workout % (id %)', workout_external_id, workout_session_id;
end;
$$;
