-- Past workouts with no routine, example: copy this file once per week of logs.
--
-- A workout is identified by its date and session type. Safe to rerun: each run
-- replaces the sets of the workouts listed here, so to fix a mistake, edit the file
-- and run it again. A workout taken out of the file stays in the database.
-- Workouts are saved without a routine. To say later that one followed a routine
-- session, call link_workout(workout id, routine, session name).
--
-- All or nothing: if anything is wrong, the run stops and saves nothing. An exercise
-- that is not in the library is reported with the closest ones. Then either use one
-- of those here, or add the new exercise to its library file and load that first.
--
-- Fill in user_email and the two lists. No comma after the last row.
--   type        a session type slug from ref_session_types: a starter (lower, upper,
--               core, run, ...) or one of the user's own
--   start time  null when unknown, saved as noon in the user's time zone
--   load_lb     total load in lb: the bar included, both dumbbells counted
--   load_type   barbell, dumbbell_pair, cable, ... (ref_load_types), null with no load
--   side        left or right for a per_side exercise, one row each with the same set
--               number; null for any other. alternate_side reps count both sides
--
--   npx supabase db query [--remote] -f supabase/examples/workouts/backfill.sql
do $$
declare
    user_email constant text := 'demo@example.com';
    person uuid := public.user_id_for(user_email);
    time_zone text := public.user_time_zone(person);
    problems text;
begin
    create temp table new_workouts (
        day date, type text, start_time time, notes text,
        primary key (day, type)
    ) on commit drop;
    create temp table new_sets (
        day date, type text, exercise text, set_number integer, side text, reps integer,
        duration_s numeric, distance_m numeric, load_lb numeric, load_type text, notes text
    ) on commit drop;

    insert into new_workouts values
        -- date, type, start time, notes
        ('2026-11-02', 'lower', null, null),
        ('2026-11-04', 'upper', '18:30', 'felt slow');

    insert into new_sets values
        -- date, type, exercise, set, side, reps, duration_s, distance_m, load_lb, load_type, notes
        ('2026-11-02', 'lower', 'back_squat', 1, null, 5, null, null, 165, 'barbell', null),
        ('2026-11-02', 'lower', 'back_squat', 2, null, 5, null, null, 165, 'barbell', null),
        ('2026-11-02', 'lower', 'split_squat', 1, 'left', 8, null, null, 60, 'dumbbell_pair', null),
        ('2026-11-02', 'lower', 'split_squat', 1, 'right', 8, null, null, 60, 'dumbbell_pair', null),
        ('2026-11-04', 'upper', 'pull_up', 1, null, 8, null, null, null, null, null),
        ('2026-11-04', 'upper', 'side_plank', 1, 'left', null, 30, null, null, null, null),
        ('2026-11-04', 'upper', 'side_plank', 1, 'right', null, 30, null, null, null, null);

    -- Nothing below changes from week to week.

    select string_agg(format('%s (closest: %s)', u.exercise, coalesce(
        (select string_agg(s.slug, ', ' order by s.score desc, s.slug)
         from public.suggest_exercises(u.exercise, person) as s), 'none')), '; ' order by u.exercise)
    into problems
    from (select distinct n.exercise from new_sets as n) as u
    where not exists (
        select 1 from public.exercises as e
        where (e.user_id = person or e.user_id is null) and e.slug = u.exercise
    );
    if problems is not null then
        raise exception 'nothing saved, not in the exercise library: %', problems;
    end if;

    select string_agg(distinct w.type, ', ') into problems
    from new_workouts as w
    where not exists (
        select 1 from public.ref_session_types as t
        where (t.user_id = person or t.user_id is null) and t.slug = w.type
    );
    if problems is not null then
        raise exception 'nothing saved, not a session type: % (add it to ref_session_types first)', problems;
    end if;

    select string_agg(format('%s %s', coalesce(w.day, s.day), coalesce(w.type, s.type)), '; ')
    into problems
    from new_workouts as w
    full join (select distinct n.day, n.type from new_sets as n) as s
        on s.day = w.day and s.type = w.type
    where w.day is null or s.day is null;
    if problems is not null then
        raise exception 'nothing saved, in only one of the two lists: %', problems;
    end if;

    -- The user's own type wins over a starter with the same slug.
    insert into public.workout_sessions (user_id, session_type_id, performed_at, session_date, external_id, notes)
    select person,
        (select t.id from public.ref_session_types as t
         where (t.user_id = person or t.user_id is null) and t.slug = w.type
         order by t.user_id nulls last limit 1),
        (w.day + coalesce(w.start_time, '12:00')) at time zone time_zone, w.day,
        format('%s-%s', w.day, w.type), w.notes
    from new_workouts as w
    on conflict (user_id, external_id) do update set
        session_type_id = excluded.session_type_id,
        performed_at = excluded.performed_at,
        session_date = excluded.session_date,
        notes = excluded.notes;

    delete from public.sets as old
    using public.workout_sessions as w, new_workouts as n
    where old.workout_session_id = w.id and w.user_id = person
        and w.external_id = format('%s-%s', n.day, n.type);

    insert into public.sets (user_id, workout_session_id, exercise_id, set_number, side, reps, duration_s, distance_m, load_lb, load_type, notes)
    select person, w.id, e.id, n.set_number, n.side, n.reps, n.duration_s, n.distance_m, n.load_lb, n.load_type, n.notes
    from new_sets as n
    inner join public.workout_sessions as w on w.user_id = person
        and w.external_id = format('%s-%s', n.day, n.type)
    inner join public.exercises as e on (e.user_id = person or e.user_id is null) and e.slug = n.exercise;

    raise notice 'saved % workouts, % sets',
        (select count(*) from new_workouts), (select count(*) from new_sets);
end;
$$;
