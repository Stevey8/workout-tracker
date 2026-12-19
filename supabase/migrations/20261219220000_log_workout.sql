-- One call to log a workout: all of it is saved, or nothing.
--
-- It takes standard values only: total load in lb, one row per set (per side for a
-- per_side exercise), exercises by slug. Turning anyone's own way of writing logs
-- into that happens before the call, so no shorthand rule ever lives here.
--
--   select log_workout('{
--     "performed_at": "2026-12-14T18:00-05:00",
--     "session": "leg",
--     "plan": "base",
--     "notes": "squat: go for 8 reps",
--     "sets": [
--       {"exercise": "squat", "set": 1, "reps": 5, "load_lb": 165, "load_type": "barbell"},
--       {"exercise": "split_squat", "set": 1, "side": "left", "reps": 8, "load_lb": 60, "load_type": "dumbbell_pair"}
--     ]
--   }');
--
-- workout   performed_at (with its UTC offset), session and sets are required.
--           plan stamps the current version of that plan, which must have the session.
--           external_id defaults to <date>-<session>, the date as written.
-- sets      exercise, set, side, reps, duration_s, distance_m, load_lb, load_type, notes
-- overwrite replaces the sets, time, session and notes of a workout already logged.
--           Its plan version never changes.
--
-- Returns {"status": ...}:
--   logged, overwritten   with workout_id and the number of set rows
--   already_logged        nothing changed, with the workout_id
--   unknown_exercises     nothing saved, with the closest exercises for each name
-- Anything else that is wrong raises an error that names the set.
--
-- workout_owner is the signed-in user; scripts run as the database owner pass it.
-- It runs with the caller's rights, so a user can only log for themselves.
create function public.log_workout(
    workout jsonb,
    overwrite boolean default false,
    workout_owner uuid default auth.uid()
) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
    bad text;
    unknown jsonb;
    item jsonb;
    n integer := 0;
    performed timestamptz;
    ext_id text;
    found_id bigint;
    version_id bigint;
    plan_body jsonb;
    result_status text := 'logged';
begin
    if workout_owner is null then
        raise exception 'no workout owner: sign in, or pass workout_owner'
            using errcode = 'invalid_parameter_value';
    end if;

    -- Shape. Unknown keys are refused, so a misspelled one is never ignored.
    if jsonb_typeof(workout) is distinct from 'object'
        or jsonb_typeof(workout -> 'sets') is distinct from 'array'
        or jsonb_array_length(workout -> 'sets') = 0 then
        raise exception 'workout must be an object with a non-empty "sets" array'
            using errcode = 'invalid_parameter_value';
    end if;
    select string_agg(k, ', ') into bad from jsonb_object_keys(workout) as k
    where k not in ('performed_at', 'session', 'plan', 'external_id', 'notes', 'sets');
    if bad is not null then
        raise exception 'unknown keys in workout: %', bad using errcode = 'invalid_parameter_value';
    end if;
    if coalesce(workout ->> 'session', '') !~ '^[a-z0-9_]+$' then
        raise exception 'session must be a lowercase slug, got %', coalesce(workout ->> 'session', 'nothing')
            using errcode = 'invalid_parameter_value';
    end if;
    -- Without an offset the time would silently be read as UTC.
    if coalesce(workout ->> 'performed_at', '')
        !~ '^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}(:?\d{2})?)$' then
        raise exception 'performed_at must be a date and time with a UTC offset, such as 2026-12-14T18:00-05:00, got %',
            coalesce(workout ->> 'performed_at', 'nothing')
            using errcode = 'invalid_parameter_value';
    end if;
    performed := (workout ->> 'performed_at')::timestamptz;
    ext_id := coalesce(workout ->> 'external_id',
        left(workout ->> 'performed_at', 10) || '-' || (workout ->> 'session'));

    for item in select s.value from jsonb_array_elements(workout -> 'sets') as s loop
        n := n + 1;
        if jsonb_typeof(item) <> 'object' or coalesce(item ->> 'exercise', '') = '' then
            raise exception 'set row % needs an "exercise"', n using errcode = 'invalid_parameter_value';
        end if;
        select string_agg(k, ', ') into bad from jsonb_object_keys(item) as k
        where k not in ('exercise', 'set', 'side', 'reps', 'duration_s', 'distance_m', 'load_lb', 'load_type', 'notes');
        if bad is not null then
            raise exception 'unknown keys in set row %: %', n, bad using errcode = 'invalid_parameter_value';
        end if;
    end loop;

    -- Exercises not in the library are an answer, not an error: the caller picks one
    -- of the closest, or adds the exercise, and calls again.
    select jsonb_agg(jsonb_build_object('typed', u.typed, 'closest', coalesce((
        select jsonb_agg(jsonb_build_object('slug', c.slug, 'name', c.name, 'score', round(c.score::numeric, 2))
            order by c.score desc, c.slug)
        from public.suggest_exercises(u.typed, workout_owner) as c
    ), '[]')) order by u.typed) into unknown
    from (
        select distinct s.value ->> 'exercise' as typed from jsonb_array_elements(workout -> 'sets') as s
    ) as u
    where not exists (
        select 1 from public.exercises as e where e.owner_id = workout_owner and e.slug = u.typed
    );
    if unknown is not null then
        return jsonb_build_object('status', 'unknown_exercises', 'unknown', unknown);
    end if;

    if workout ->> 'plan' is not null then
        select c.plan_version_id, c.body into version_id, plan_body from public.current_plans as c
        where c.owner_id = workout_owner and c.slug = workout ->> 'plan';
        if not found then
            raise exception 'unknown plan %', workout ->> 'plan' using errcode = 'no_data_found';
        end if;
        if not plan_body -> 'sessions' ? (workout ->> 'session') then
            raise exception 'plan % has no session %', workout ->> 'plan', workout ->> 'session'
                using errcode = 'invalid_parameter_value';
        end if;
    end if;

    insert into public.workouts as w (owner_id, plan_version_id, session_key, performed_at, external_id, notes)
    values (workout_owner, version_id, workout ->> 'session', performed, ext_id, workout ->> 'notes')
    on conflict (owner_id, external_id) do nothing
    returning w.id into found_id;

    if found_id is null then
        select w.id into found_id from public.workouts as w
        where w.owner_id = workout_owner and w.external_id = ext_id
        for update;
        if not overwrite then
            return jsonb_build_object('status', 'already_logged', 'workout_id', found_id);
        end if;
        update public.workouts as w set
            session_key = workout ->> 'session', performed_at = performed, notes = workout ->> 'notes'
        where w.id = found_id;
        delete from public.sets as s where s.workout_id = found_id;
        result_status := 'overwritten';
    end if;

    n := 0;
    for item in select s.value from jsonb_array_elements(workout -> 'sets') as s loop
        n := n + 1;
        begin
            insert into public.sets (owner_id, workout_id, exercise_id, set_number, side, reps,
                duration_s, distance_m, load_lb, load_type, notes)
            select workout_owner, found_id, e.id, (item ->> 'set')::integer, item ->> 'side', (item ->> 'reps')::integer,
                (item ->> 'duration_s')::numeric, (item ->> 'distance_m')::numeric,
                (item ->> 'load_lb')::numeric, item ->> 'load_type', item ->> 'notes'
            from public.exercises as e
            where e.owner_id = workout_owner and e.slug = item ->> 'exercise';
        exception when others then
            raise exception 'set row % (%): %', n, item ->> 'exercise', sqlerrm using errcode = sqlstate;
        end;
    end loop;

    return jsonb_build_object('status', result_status, 'workout_id', found_id, 'sets', n);
end;
$$;

revoke execute on function public.log_workout(jsonb, boolean, uuid) from public, anon;
grant execute on function public.log_workout(jsonb, boolean, uuid) to authenticated;
