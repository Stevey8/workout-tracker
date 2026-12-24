-- Drop slots. A routine session simply lists its exercises: no order, no slot a set
-- fills, no dated swaps. Changing an exercise means a new routine version.
--   - sets.routine_exercise_id: which slot a set filled (only ever derivable)
--   - slot_assignments: dated swaps of a slot's exercise (never used)
--   - routine_exercises.suggested_order: the order of a session's exercises
--   - slot_for() and the triggers that kept sets matched to slots
-- routine_exercises stays: the exercises of each routine session, as before.

-- ============================================================ checks

-- Nothing in the stored set slots is lost: every one equals the one worked out.
do $$
declare
    n bigint;
begin
    select count(*) into n
    from public.sets as s
    inner join public.workout_sessions as w on w.id = s.workout_session_id
    where s.routine_exercise_id is distinct from public.slot_for(w.routine_session_id, s.exercise_id, w.session_date);
    if n > 0 then
        raise exception '% sets have a stored slot that differs from the worked-out one: look at them first', n;
    end if;
    select count(*) into n from public.slot_assignments;
    if n > 0 then
        raise notice 'dropping % slot assignments', n;
    end if;
end;
$$;

-- ============================================================ views (they read the dropped columns)

drop view public.current_routine_sessions;
drop view public.current_routine_exercises;
drop view public.set_log;

create or replace view public.current_routines with (security_invoker = true) as
select distinct on (r.id)
    r.user_id,
    r.slug,
    r.name,
    v.version_no,
    v.change_note,
    v.created_at as committed_at,
    d.started_on,
    d.last_used_on,
    (
        select string_agg(format('%s (%s)', s.name,
            (select count(*) from public.routine_exercises as x where x.routine_session_id = s.id)), ', ' order by s.name)
        from public.routine_sessions as s where s.routine_version_id = v.id
    ) as sessions,
    r.id as routine_id,
    v.id as routine_version_id,
    -- The version in the shape commit_routine_version takes, exercise ids sorted, so
    -- scripts can tell whether anything changed before they commit.
    (
        select jsonb_build_object('sessions', coalesce(jsonb_object_agg(s.name,
            jsonb_build_object('exercise_ids', (
                select coalesce(jsonb_agg(x.exercise_id order by x.exercise_id), '[]'::jsonb)
                from public.routine_exercises as x where x.routine_session_id = s.id))
            || case when s.notes is not null then jsonb_build_object('notes', s.notes) else '{}'::jsonb end
            || case when t.slug <> s.name then jsonb_build_object('type', t.slug) else '{}'::jsonb end
        ), '{}'::jsonb))
        from public.routine_sessions as s
        inner join public.ref_session_types as t on t.id = s.session_type_id
        where s.routine_version_id = v.id
    ) as body
from public.routines as r
inner join public.routine_versions as v on v.routine_id = r.id
inner join public.routine_version_dates as d on d.routine_version_id = v.id
order by r.id, v.version_no desc;

comment on view public.current_routines is
    'One row per routine: its latest version. sessions lists each session with its number of exercises.';

-- One row per exercise of each session of the current routine version.
create view public.current_routine_exercises with (security_invoker = true) as
select
    c.user_id,
    c.slug as routine_slug,
    c.version_no as routine_version,
    s.name as session_name,
    t.slug as session_type,
    e.id as exercise_id,
    e.slug as exercise_slug,
    e.name as exercise_name,
    e.log_format,
    e.laterality,
    e.is_composite
from public.current_routines as c
inner join public.routine_sessions as s on s.routine_version_id = c.routine_version_id
inner join public.ref_session_types as t on t.id = s.session_type_id
inner join public.routine_exercises as x on x.routine_session_id = s.id
inner join public.exercises as e on e.id = x.exercise_id;

comment on view public.current_routine_exercises is
    'One row per exercise of each session of the current routine version.';

create view public.current_routine_sessions with (security_invoker = true) as
select
    c.user_id,
    c.slug as routine_slug,
    c.version_no as routine_version,
    s.name as session_name,
    t.slug as session_type,
    (select count(*)::integer from public.routine_exercises as x where x.routine_session_id = s.id) as exercises,
    done.last_session_date,
    coalesce(done.times, 0) as times_done,
    (
        select string_agg(x.exercise_name, '; ' order by x.exercise_name)
        from public.current_routine_exercises as x
        where x.user_id = c.user_id and x.routine_slug = c.slug and x.session_name = s.name
    ) as exercise_names
from public.current_routines as c
inner join public.routine_sessions as s on s.routine_version_id = c.routine_version_id
inner join public.ref_session_types as t on t.id = s.session_type_id
left join lateral (
    -- Under any version of the routine: changing one session does not reset the others.
    select max(w.session_date) as last_session_date, count(*)::integer as times
    from public.workout_sessions as w
    inner join public.routine_sessions as ws on ws.id = w.routine_session_id
    inner join public.routine_versions as v on v.id = ws.routine_version_id
    where v.routine_id = c.routine_id and ws.name = s.name
) as done on true;

comment on view public.current_routine_sessions is
    'One row per session of the current routine: what is in it, how often and when it was last done.';

create view public.set_log with (security_invoker = true) as
select
    s.user_id,
    w.id as workout_session_id,
    w.session_date,
    w.performed_at,
    t.slug as session_type,
    r.slug as routine_slug,
    v.version_no as routine_version,
    rs.name as routine_session,
    e.id as exercise_id,
    e.slug as exercise_slug,
    e.name as exercise_name,
    s.side,
    s.id as set_id,
    s.set_number,
    s.set_type,
    s.reps,
    s.duration_s,
    s.distance_m,
    s.load_lb,
    s.load_type,
    s.actual_rpe,
    src.slug as source,
    s.notes,
    s.optional_metrics
from public.sets as s
inner join public.workout_sessions as w on w.id = s.workout_session_id
inner join public.exercises as e on e.id = s.exercise_id
inner join public.ref_session_types as t on t.id = w.session_type_id
left join public.routine_sessions as rs on rs.id = w.routine_session_id
left join public.routine_versions as v on v.id = rs.routine_version_id
left join public.routines as r on r.id = v.routine_id
left join public.ref_workout_sources as src on src.id = s.source_id;

revoke all on public.current_routine_exercises, public.current_routine_sessions, public.set_log from anon;
revoke insert, update, delete, truncate, references, trigger
    on public.current_routine_exercises, public.current_routine_sessions, public.set_log from authenticated;

-- ============================================================ functions

-- log_workout no longer matches sets to slots.
create or replace function public.log_workout(
    workout jsonb,
    overwrite boolean default false,
    workout_user uuid default auth.uid()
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
    day date;
    ext_id text;
    found_id bigint;
    type_id bigint;
    type_slug text;
    rsession_id bigint;
    result_status text := 'logged';
begin
    if workout_user is null then
        raise exception 'no workout user: sign in, or pass workout_user'
            using errcode = 'invalid_parameter_value';
    end if;

    -- Shape. Unknown keys are refused, so a misspelled one is never ignored.
    if jsonb_typeof(workout) is distinct from 'object'
        or jsonb_typeof(workout -> 'sets') is distinct from 'array'
        or jsonb_array_length(workout -> 'sets') = 0 then
        raise exception 'workout must be an object with a non-empty "sets" array'
            using errcode = 'invalid_parameter_value';
    end if;
    if workout ? 'session' or workout ? 'plan' then
        raise exception '"session" and "plan" are gone: use "routine" with "routine_session", or "type"'
            using errcode = 'invalid_parameter_value';
    end if;
    select string_agg(k, ', ') into bad from jsonb_object_keys(workout) as k
    where k not in ('performed_at', 'routine', 'routine_session', 'type', 'external_id', 'notes', 'source', 'sets');
    if bad is not null then
        raise exception 'unknown keys in workout: %', bad using errcode = 'invalid_parameter_value';
    end if;
    if (workout ->> 'routine' is null) <> (workout ->> 'routine_session' is null) then
        raise exception '"routine" and "routine_session" go together'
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
    day := (performed at time zone public.user_time_zone(workout_user))::date;

    for item in select s.value from jsonb_array_elements(workout -> 'sets') as s loop
        n := n + 1;
        if jsonb_typeof(item) <> 'object' or coalesce(item ->> 'exercise', '') = '' then
            raise exception 'set row % needs an "exercise"', n using errcode = 'invalid_parameter_value';
        end if;
        select string_agg(k, ', ') into bad from jsonb_object_keys(item) as k
        where k not in ('exercise', 'set', 'side', 'reps', 'duration_s', 'distance_m', 'load_lb', 'load_type',
            'notes', 'set_type', 'rpe', 'source', 'optional_metrics');
        if bad is not null then
            raise exception 'unknown keys in set row %: %', n, bad using errcode = 'invalid_parameter_value';
        end if;
    end loop;

    -- Exercises not in the library (own or starter) are an answer, not an error.
    select jsonb_agg(jsonb_build_object('typed', u.typed, 'closest', coalesce((
        select jsonb_agg(jsonb_build_object('slug', c.slug, 'name', c.name, 'score', round(c.score::numeric, 2))
            order by c.score desc, c.slug)
        from public.suggest_exercises(u.typed, workout_user) as c
    ), '[]')) order by u.typed) into unknown
    from (
        select distinct s.value ->> 'exercise' as typed from jsonb_array_elements(workout -> 'sets') as s
    ) as u
    where not exists (
        select 1 from public.exercises as e
        where (e.user_id = workout_user or e.user_id is null) and e.slug = u.typed
    );
    if unknown is not null then
        return jsonb_build_object('status', 'unknown_exercises', 'unknown', unknown);
    end if;

    select string_agg(distinct x.slug, ', ') into bad
    from (
        select coalesce(s.value ->> 'source', workout ->> 'source') as slug
        from jsonb_array_elements(workout -> 'sets') as s
    ) as x
    where x.slug is not null and x.slug <> 'manual'  -- manual = no source
        and not exists (select 1 from public.ref_workout_sources as r where r.slug = x.slug);
    if bad is not null then
        raise exception 'unknown source: %', bad using errcode = 'invalid_parameter_value';
    end if;

    if workout ->> 'routine' is not null then
        select rs.id, rs.session_type_id, t.slug into rsession_id, type_id, type_slug
        from public.routines as r
        inner join public.routine_versions as v on v.routine_id = r.id
        inner join public.routine_sessions as rs on rs.routine_version_id = v.id
        inner join public.ref_session_types as t on t.id = rs.session_type_id
        where r.user_id = workout_user and r.slug = workout ->> 'routine'
            and rs.name = workout ->> 'routine_session'
            and v.version_no = (select max(v2.version_no) from public.routine_versions as v2 where v2.routine_id = r.id);
        if not found then
            if not exists (select 1 from public.routines as r
                           where r.user_id = workout_user and r.slug = workout ->> 'routine') then
                raise exception 'unknown routine %', workout ->> 'routine' using errcode = 'no_data_found';
            end if;
            raise exception 'routine % has no session %', workout ->> 'routine', workout ->> 'routine_session'
                using errcode = 'invalid_parameter_value';
        end if;
        if workout ->> 'type' is not null and workout ->> 'type' <> type_slug then
            raise exception 'routine session % is of type %, not %', workout ->> 'routine_session', type_slug, workout ->> 'type'
                using errcode = 'invalid_parameter_value';
        end if;
    else
        type_slug := coalesce(nullif(btrim(workout ->> 'type'), ''), 'full_body');
        select t.id into type_id from public.ref_session_types as t
        where t.slug = type_slug and (t.user_id = workout_user or t.user_id is null)
        order by t.user_id nulls last
        limit 1;
        if not found then
            raise exception 'unknown session type %', type_slug using errcode = 'no_data_found';
        end if;
    end if;

    ext_id := coalesce(workout ->> 'external_id', day::text || '-' || coalesce(workout ->> 'routine_session', type_slug));

    insert into public.workout_sessions as w
        (user_id, session_type_id, routine_session_id, session_date, performed_at, external_id, notes)
    values (workout_user, type_id, rsession_id, day, performed, ext_id, workout ->> 'notes')
    on conflict (user_id, external_id) do nothing
    returning w.id into found_id;

    if found_id is null then
        select w.id into found_id from public.workout_sessions as w
        where w.user_id = workout_user and w.external_id = ext_id
        for update;
        if not overwrite then
            return jsonb_build_object('status', 'already_logged', 'workout_session_id', found_id);
        end if;
        delete from public.sets as s where s.workout_session_id = found_id;
        update public.workout_sessions as w set
            routine_session_id = rsession_id, session_type_id = type_id, session_date = day,
            performed_at = performed, notes = workout ->> 'notes'
        where w.id = found_id;
        result_status := 'overwritten';
    end if;

    n := 0;
    for item in select s.value from jsonb_array_elements(workout -> 'sets') as s loop
        n := n + 1;
        begin
            insert into public.sets (user_id, workout_session_id, exercise_id, source_id,
                set_type, set_number, side, reps, duration_s, distance_m, load_lb, load_type,
                actual_rpe, optional_metrics, notes)
            select workout_user, found_id, e.id,
                (select r.id from public.ref_workout_sources as r
                 where r.slug = nullif(coalesce(item ->> 'source', workout ->> 'source'), 'manual')),
                coalesce(item ->> 'set_type', 'working'),
                (item ->> 'set')::integer, item ->> 'side', (item ->> 'reps')::integer,
                (item ->> 'duration_s')::numeric, (item ->> 'distance_m')::numeric,
                (item ->> 'load_lb')::numeric, item ->> 'load_type',
                (item ->> 'rpe')::numeric, nullif(item -> 'optional_metrics', 'null'::jsonb), item ->> 'notes'
            from public.exercises as e
            where (e.user_id = workout_user or e.user_id is null) and e.slug = item ->> 'exercise';
        exception when others then
            raise exception 'set row % (%): %', n, item ->> 'exercise', sqlerrm using errcode = sqlstate;
        end;
    end loop;

    return jsonb_build_object('status', result_status, 'workout_session_id', found_id,
        'session_type', type_slug, 'sets', n);
end;
$$;

-- commit_routine_version no longer stores an order.
create or replace function public.commit_routine_version(
    routine_slug text,
    body jsonb,
    change_note text default null,
    routine_user uuid default auth.uid()
) returns public.routine_versions
language plpgsql
set search_path = ''
as $$
declare
    target public.routines;
    latest public.routine_versions;
    session record;
    bad_keys text[];
    missing bigint[];
    missing_types text[];
    result public.routine_versions;
begin
    if routine_user is null then
        raise exception 'no routine user: sign in, or pass routine_user'
            using errcode = 'invalid_parameter_value';
    end if;

    -- Locking the routine serializes commits, so version numbers cannot collide.
    select * into target from public.routines as r
    where r.slug = routine_slug and r.user_id = routine_user
    for update;
    if not found then
        raise exception 'unknown routine %', routine_slug using errcode = 'no_data_found';
    end if;

    if jsonb_typeof(body) is distinct from 'object'
        or jsonb_typeof(body -> 'sessions') is distinct from 'object' then
        raise exception 'body must be an object with a "sessions" object'
            using errcode = 'invalid_parameter_value';
    end if;
    select array_agg(k) into bad_keys from jsonb_object_keys(body) as k where k <> 'sessions';
    if bad_keys is not null then
        raise exception 'unknown keys in body: % (a version note is change_note, a phase is a cycle)', bad_keys
            using errcode = 'invalid_parameter_value';
    end if;

    for session in select s.key, s.value from jsonb_each(body -> 'sessions') as s loop
        if btrim(session.key) = '' then
            raise exception 'a session needs a name' using errcode = 'invalid_parameter_value';
        end if;
        if jsonb_typeof(session.value) is distinct from 'object'
            or jsonb_typeof(session.value -> 'exercise_ids') is distinct from 'array' then
            raise exception 'session % needs an "exercise_ids" array', session.key
                using errcode = 'invalid_parameter_value';
        end if;
        select array_agg(k) into bad_keys
        from jsonb_object_keys(session.value) as k
        where k not in ('exercise_ids', 'notes', 'type');
        if bad_keys is not null then
            raise exception 'unknown keys in session %: %', session.key, bad_keys
                using errcode = 'invalid_parameter_value';
        end if;
        if exists (
            select 1 from jsonb_array_elements(session.value -> 'exercise_ids') as e
            where jsonb_typeof(e) <> 'number' or e::numeric <> trunc(e::numeric)
        ) then
            raise exception 'session %: exercise ids must be whole numbers', session.key
                using errcode = 'invalid_parameter_value';
        end if;
        if (select count(*) <> count(distinct e) from jsonb_array_elements(session.value -> 'exercise_ids') as e) then
            raise exception 'session %: an exercise is listed twice', session.key
                using errcode = 'invalid_parameter_value';
        end if;
    end loop;

    select array_agg(distinct ids.id order by ids.id) into missing
    from (
        select e::bigint as id
        from jsonb_each(body -> 'sessions') as s,
            jsonb_array_elements(s.value -> 'exercise_ids') as e
    ) as ids
    where not exists (
        select 1 from public.exercises as x
        where x.id = ids.id and (x.user_id = target.user_id or x.user_id is null)
    );
    if missing is not null then
        raise exception 'unknown exercise ids: %', missing using errcode = 'foreign_key_violation';
    end if;

    select array_agg(distinct coalesce(s.value ->> 'type', s.key)) into missing_types
    from jsonb_each(body -> 'sessions') as s
    where not exists (
        select 1 from public.ref_session_types as t
        where t.slug = coalesce(s.value ->> 'type', s.key)
            and (t.user_id = target.user_id or t.user_id is null)
    );
    if missing_types is not null then
        raise exception 'unknown session types: % (add them to ref_session_types first)', missing_types
            using errcode = 'foreign_key_violation';
    end if;

    select * into latest from public.routine_versions as v
    where v.routine_id = target.id
    order by v.version_no desc
    limit 1;

    perform set_config('tracker.committing_routine_version', 'on', true);

    if latest.id is not null
        and not exists (
            select 1 from public.workout_sessions as w
            inner join public.routine_sessions as rs on rs.id = w.routine_session_id
            where rs.routine_version_id = latest.id)
        and not exists (
            select 1 from public.prescriptions as p
            inner join public.routine_exercises as x on x.id = p.routine_exercise_id
            inner join public.routine_sessions as rs on rs.id = x.routine_session_id
            where rs.routine_version_id = latest.id) then
        -- Unused: rewrite in place.
        delete from public.routine_sessions as rs where rs.routine_version_id = latest.id;
        update public.routine_versions as v
        set change_note = coalesce(commit_routine_version.change_note, v.change_note)
        where v.id = latest.id
        returning * into result;
    else
        insert into public.routine_versions (user_id, routine_id, version_no, change_note)
        values (target.user_id, target.id, coalesce(latest.version_no, 0) + 1, change_note)
        returning * into result;
    end if;

    insert into public.routine_sessions (user_id, routine_version_id, session_type_id, name, notes)
    select target.user_id, result.id,
        (select t.id from public.ref_session_types as t
         where t.slug = coalesce(s.value ->> 'type', s.key)
             and (t.user_id = target.user_id or t.user_id is null)
         order by t.user_id nulls last limit 1),
        s.key, s.value ->> 'notes'
    from jsonb_each(body -> 'sessions') as s;

    insert into public.routine_exercises (user_id, routine_session_id, exercise_id)
    select target.user_id, rs.id, x.id::bigint
    from public.routine_sessions as rs
    cross join lateral jsonb_array_elements_text(body -> 'sessions' -> rs.name -> 'exercise_ids') as x (id)
    where rs.routine_version_id = result.id;

    perform set_config('tracker.committing_routine_version', 'off', true);
    return result;
end;
$$;

-- merge_into_starter no longer moves slot assignments.
create or replace function public.merge_into_starter(own_exercise_id bigint, starter_id bigint) returns void
language plpgsql
set search_path = ''
as $$
declare
    own public.exercises;
    starter public.exercises;
begin
    select * into own from public.exercises as e where e.id = own_exercise_id;
    select * into starter from public.exercises as e where e.id = starter_id;
    if own.id is null or own.user_id is null then
        raise exception 'exercise % is not a user''s own exercise', own_exercise_id;
    end if;
    if starter.id is null or starter.user_id is not null then
        raise exception 'exercise % is not a starter', starter_id;
    end if;

    perform set_config('tracker.maintenance', 'on', true);

    -- Text: the user's description and cues, and any notes, go to their note on the starter.
    insert into public.exercise_notes as n (user_id, exercise_id, notes, cues)
    select own.user_id, starter.id,
        nullif(concat_ws(E'\n\n', nullif(own.description, starter.description), old_note.notes), ''),
        array(select c from unnest(own.cues || coalesce(old_note.cues, '{}')) as c
              where c <> all (starter.cues))
    from (select 1) as one
    left join public.exercise_notes as old_note
        on old_note.user_id = own.user_id and old_note.exercise_id = own.id
    on conflict (user_id, exercise_id) do update set
        notes = nullif(concat_ws(E'\n\n', n.notes, excluded.notes), ''),
        cues = n.cues || excluded.cues;
    delete from public.exercise_notes as n where n.exercise_id = own.id;
    delete from public.exercise_notes as n
    where n.exercise_id = starter.id and n.user_id = own.user_id and n.notes is null and n.cues = '{}';

    update public.sets set exercise_id = starter.id where exercise_id = own.id;
    update public.routine_exercises set exercise_id = starter.id where exercise_id = own.id;
    update public.rep_max_records set exercise_id = starter.id where exercise_id = own.id;

    -- Relationships: drop those that would become a self-link or repeat a row the
    -- user already sees (their own or a starter's), then repoint the rest.
    delete from public.exercise_relationships as r
    using (
        select x.id, x.user_id, x.relationship_type,
            case when x.relationship_type = 'alternative' then least(x.f, x.t) else x.f end as f,
            case when x.relationship_type = 'alternative' then greatest(x.f, x.t) else x.t end as t
        from (
            select r2.id, r2.user_id, r2.relationship_type,
                case when r2.from_exercise_id = own.id then starter.id else r2.from_exercise_id end as f,
                case when r2.to_exercise_id = own.id then starter.id else r2.to_exercise_id end as t
            from public.exercise_relationships as r2
            where own.id in (r2.from_exercise_id, r2.to_exercise_id)
        ) as x
    ) as moved
    where r.id = moved.id and (
        moved.f = moved.t
        or exists (
            select 1 from public.exercise_relationships as o
            where o.id <> moved.id
                and (o.user_id is null or o.user_id = moved.user_id)
                and o.relationship_type = moved.relationship_type
                and o.from_exercise_id = moved.f and o.to_exercise_id = moved.t
        )
    );
    update public.exercise_relationships as r set
        from_exercise_id = case when r.relationship_type = 'alternative'
            then least(m.f, m.t) else m.f end,
        to_exercise_id = case when r.relationship_type = 'alternative'
            then greatest(m.f, m.t) else m.t end
    from (
        select r2.id,
            case when r2.from_exercise_id = own.id then starter.id else r2.from_exercise_id end as f,
            case when r2.to_exercise_id = own.id then starter.id else r2.to_exercise_id end as t
        from public.exercise_relationships as r2
        where own.id in (r2.from_exercise_id, r2.to_exercise_id)
    ) as m
    where r.id = m.id;

    delete from public.exercises as e where e.id = own.id;

    perform set_config('tracker.maintenance', 'off', true);
end;
$$;

drop trigger sets_check_slot on public.sets;
drop function public.check_set_slot();
drop trigger workout_sessions_rematch_sets on public.workout_sessions;
drop function public.rematch_sets_to_slots();
drop function public.slot_for(bigint, bigint, date);

-- ============================================================ drops

alter table public.sets drop column routine_exercise_id;  -- its foreign key and index go with it
drop table public.slot_assignments;                       -- its policy, trigger and indexes go with it
alter table public.routine_exercises drop column suggested_order;
