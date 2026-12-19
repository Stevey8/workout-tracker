-- Past workouts with no plan, example: copy this file once per week of logs.
--
-- A workout is identified by its date and session. Safe to rerun: each run replaces
-- the sets of the workouts listed here, so to fix a mistake, edit the file and run
-- it again. A workout taken out of the file stays in the database.
-- Workouts are saved without a plan version, and that cannot be changed later.
--
-- All or nothing: if anything is wrong, the run stops and saves nothing. An exercise
-- that is not in the library is reported with the closest ones. Then either use one
-- of those here, or add the new exercise to its library file and load that first.
--
-- Fill in owner_email, time_zone and the two lists. No comma after the last row.
--   start time  null when unknown, saved as noon
--   load_lb     total load in lb: the bar included, both dumbbells counted
--   load_type   barbell, dumbbell_pair, cable, ... (ref_load_types), null with no load
--   side        left or right for a per_side exercise, one row each with the same set
--               number; null for any other. alternate_side reps count both sides
--
--   npx supabase db query [--remote] -f supabase/examples/workouts/backfill.sql
do $$
declare
    owner_email constant text := 'demo@example.com';
    time_zone constant text := 'America/New_York';
    owner uuid := public.owner_id_for(owner_email);
    problems text;
begin
    create temp table new_workouts (
        day date, session text, start_time time, notes text,
        primary key (day, session)
    ) on commit drop;
    create temp table new_sets (
        day date, session text, exercise text, set_number integer, side text, reps integer,
        duration_s numeric, distance_m numeric, load_lb numeric, load_type text, notes text
    ) on commit drop;

    insert into new_workouts values
        -- date, session, start time, notes
        ('2026-11-02', 'lower', null, null),
        ('2026-11-04', 'upper', '18:30', 'felt slow');

    insert into new_sets values
        -- date, session, exercise, set, side, reps, duration_s, distance_m, load_lb, load_type, notes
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
         from public.suggest_exercises(u.exercise, owner) as s), 'none')), '; ' order by u.exercise)
    into problems
    from (select distinct n.exercise from new_sets as n) as u
    where not exists (
        select 1 from public.exercises as e where e.owner_id = owner and e.slug = u.exercise
    );
    if problems is not null then
        raise exception 'nothing saved, not in the exercise library: %', problems;
    end if;

    select string_agg(format('%s %s', coalesce(w.day, s.day), coalesce(w.session, s.session)), '; ')
    into problems
    from new_workouts as w
    full join (select distinct n.day, n.session from new_sets as n) as s
        on s.day = w.day and s.session = w.session
    where w.day is null or s.day is null;
    if problems is not null then
        raise exception 'nothing saved, in only one of the two lists: %', problems;
    end if;

    insert into public.workouts (owner_id, session_key, performed_at, external_id, notes)
    select owner, w.session, (w.day + coalesce(w.start_time, '12:00')) at time zone time_zone,
        format('backfill-%s-%s', w.day, w.session), w.notes
    from new_workouts as w
    on conflict (owner_id, external_id) do update set
        performed_at = excluded.performed_at,
        notes = excluded.notes;

    delete from public.sets as old
    using public.workouts as w, new_workouts as n
    where old.workout_id = w.id and w.owner_id = owner
        and w.external_id = format('backfill-%s-%s', n.day, n.session);

    insert into public.sets (owner_id, workout_id, exercise_id, set_number, side, reps, duration_s, distance_m, load_lb, load_type, notes)
    select owner, w.id, e.id, n.set_number, n.side, n.reps, n.duration_s, n.distance_m, n.load_lb, n.load_type, n.notes
    from new_sets as n
    inner join public.workouts as w on w.owner_id = owner
        and w.external_id = format('backfill-%s-%s', n.day, n.session)
    inner join public.exercises as e on e.owner_id = owner and e.slug = n.exercise;

    raise notice 'saved % workouts, % sets',
        (select count(*) from new_workouts), (select count(*) from new_sets);
end;
$$;
