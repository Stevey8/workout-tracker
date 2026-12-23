-- Step 9 of 11: functions and triggers. The views follow in step 11, after step 10
-- has dropped the old columns (a view would block those drops).
--
-- API changes for callers (the agent, the scripts in supabase/scripts and examples):
--   commit_plan_version(plan_slug, body, change_note, plan_owner)
--     -> commit_routine_version(routine_slug, body, change_note, routine_user)
--   log_workout(workout, overwrite, workout_owner) -> log_workout(workout, overwrite, workout_user)
--     workout keys: "plan" -> "routine", "session" -> "routine_session" or "type";
--     new "source"; set keys: new set_type, rpe, source, optional_metrics
--   suggest_exercises(typed, for_owner, ...) -> suggest_exercises(typed, for_user, ...)
--   owner_id_for(email) -> user_id_for(email)
--   new: link_workout, create_routine_from_session
--
-- Session settings that let a write through a guard, set by the functions below:
--   tracker.committing_routine_version  commit_routine_version writing a version
--   tracker.maintenance                 a migration writing starters, the merges

drop view public.current_plan_sessions;
drop view public.current_plan_exercises;
drop view public.current_plans;
drop view public.set_log;

alter function public.owner_id_for(text) rename to user_id_for;

create function public.setting_on(name text) returns boolean
language sql stable set search_path = '' as $$
    select coalesce(current_setting(name, true), '') = 'on';
$$;

-- ============================================================ starters

-- Starter rows (user_id null) change only in a migration that sets tracker.maintenance.
-- Users cannot reach them anyway (RLS); this stops a script run as the database
-- owner that forgot user_id from creating a starter by accident.
create function public.guard_starter_rows() returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if ((tg_op <> 'DELETE' and new.user_id is null) or (tg_op <> 'INSERT' and old.user_id is null))
        and not public.setting_on('tracker.maintenance') then
        raise exception 'starter rows of % change only in a migration (did a script forget user_id?)', tg_table_name
            using errcode = 'insufficient_privilege';
    end if;
    return case when tg_op = 'DELETE' then old else new end;
end;
$$;

create trigger exercises_guard_starters before insert or update or delete on public.exercises
for each row execute function public.guard_starter_rows();
create trigger exercise_relationships_guard_starters before insert or update or delete on public.exercise_relationships
for each row execute function public.guard_starter_rows();
create trigger ref_session_types_guard_starters before insert or update or delete on public.ref_session_types
for each row execute function public.guard_starter_rows();

-- A user's slug never repeats a starter's, so a slug always names one row. Adding a
-- starter whose slug a user already has is refused: merge their row first.
create function public.check_slug_against_starters() returns trigger
language plpgsql
set search_path = ''
as $$
declare
    clash boolean;
begin
    if new.user_id is not null then
        execute format('select exists (select 1 from public.%I where user_id is null and slug = $1)', tg_table_name)
            into clash using new.slug;
        if clash then
            raise exception '% is a starter slug: use the starter, or pick another slug', new.slug
                using errcode = 'unique_violation';
        end if;
    else
        execute format('select exists (select 1 from public.%I where user_id is not null and slug = $1)', tg_table_name)
            into clash using new.slug;
        if clash then
            raise exception 'users already have slug %: merge their rows into the starter first, or pick another slug', new.slug
                using errcode = 'unique_violation';
        end if;
    end if;
    return new;
end;
$$;

create trigger exercises_slug_vs_starters before insert or update of slug, user_id on public.exercises
for each row execute function public.check_slug_against_starters();
create trigger ref_session_types_slug_vs_starters before insert or update of slug, user_id on public.ref_session_types
for each row execute function public.check_slug_against_starters();

-- A user's relationship that repeats a starter's adds nothing: they already see it.
create function public.check_relationship_against_starters() returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if new.user_id is not null and exists (
        select 1 from public.exercise_relationships as r
        where r.user_id is null and r.relationship_type = new.relationship_type
            and r.from_exercise_id = new.from_exercise_id and r.to_exercise_id = new.to_exercise_id
    ) then
        raise exception 'this % is already a starter relationship', new.relationship_type
            using errcode = 'unique_violation';
    end if;
    return new;
end;
$$;

create trigger exercise_relationships_vs_starters before insert or update on public.exercise_relationships
for each row execute function public.check_relationship_against_starters();

-- Starters as well as the user's own exercises.
drop function public.suggest_exercises(text, uuid, integer);
create function public.suggest_exercises(
    typed text,
    for_user uuid default auth.uid(),
    max_results integer default 3
) returns table (slug text, name text, score real)
language sql
stable
set search_path = ''
as $$
    select e.slug, e.name, m.score
    from public.exercises as e
    cross join lateral (
        select greatest(
            extensions.similarity(replace(typed, '_', ' '), replace(e.slug, '_', ' ')),
            extensions.word_similarity(replace(typed, '_', ' '), e.name)
        ) as score
    ) as m
    where e.user_id = for_user or e.user_id is null
    order by m.score desc, e.slug
    limit max_results;
$$;

-- ============================================================ frozen routine versions

-- A version is frozen once a workout uses it. Until then commit_routine_version
-- may rewrite it in place. Account deletion deletes everything.
alter function public.reject_plan_version_change() rename to reject_routine_version_change;
create or replace function public.reject_routine_version_change() returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if tg_op = 'DELETE' and not exists (select 1 from auth.users as u where u.id = old.user_id) then
        return old;
    end if;
    if tg_op = 'UPDATE' and public.setting_on('tracker.committing_routine_version') then
        return new;
    end if;
    raise exception 'routine versions are frozen (% refused), commit a new version instead', tg_op;
end;
$$;

alter function public.require_commit_plan_version() rename to require_commit_routine_version;
create or replace function public.require_commit_routine_version() returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if not public.setting_on('tracker.committing_routine_version') then
        raise exception 'write routine versions with commit_routine_version()';
    end if;
    return new;
end;
$$;

-- Rows that never change once written. Let through: a delete cascading from a
-- parent (account deletion, or an unused version rewritten in place), a commit,
-- and a maintenance migration (merging an exercise into a starter).
create function public.reject_frozen_change() returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if public.setting_on('tracker.maintenance')
        or (tg_op = 'DELETE' and (pg_trigger_depth() > 1 or public.setting_on('tracker.committing_routine_version'))) then
        return case when tg_op = 'DELETE' then old else new end;
    end if;
    raise exception '% rows are append-only (% refused)', tg_table_name, tg_op;
end;
$$;

create trigger routine_sessions_insert_through_commit before insert on public.routine_sessions
for each row execute function public.require_commit_routine_version();
create trigger routine_sessions_frozen before update or delete on public.routine_sessions
for each row execute function public.reject_frozen_change();
create trigger routine_exercises_insert_through_commit before insert on public.routine_exercises
for each row execute function public.require_commit_routine_version();
create trigger routine_exercises_frozen before update or delete on public.routine_exercises
for each row execute function public.reject_frozen_change();
create trigger slot_assignments_append_only before update or delete on public.slot_assignments
for each row execute function public.reject_frozen_change();

-- Writes a routine version as rows. The only way to write versions, sessions and slots.
-- body: {"sessions": {"<name>": {"exercise_ids": [...], "notes": "...", "type": "<slug>"}}}
-- type is a session type slug, the user's own or a starter; it defaults to the name.
-- If no workout uses the latest version yet (and no prescription doses it), the body
-- replaces it in place, keeping its version_no. Otherwise a new version is created.
-- Slot assignments and prescriptions are never carried over.
-- Runs with the caller's rights, so a user can only ever reach their own routines.
create function public.commit_routine_version(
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

    insert into public.routine_exercises (user_id, routine_session_id, exercise_id, suggested_order)
    select target.user_id, rs.id, x.id::bigint, x.position::smallint
    from public.routine_sessions as rs
    cross join lateral jsonb_array_elements_text(body -> 'sessions' -> rs.name -> 'exercise_ids')
        with ordinality as x (id, position)
    where rs.routine_version_id = result.id;

    perform set_config('tracker.committing_routine_version', 'off', true);
    return result;
end;
$$;

drop function public.commit_plan_version(text, jsonb, text, uuid);

-- ============================================================ append-only rep maxes

create function public.reject_rep_max_change() returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if public.setting_on('tracker.maintenance') then
        return case when tg_op = 'DELETE' then old else new end;
    end if;
    if tg_op = 'DELETE' and pg_trigger_depth() > 1 then
        return old;  -- account deletion
    end if;
    -- Deleting the source set unlinks the record (the foreign key's set null). Allowed; nothing else is.
    if tg_op = 'UPDATE' and new.source_set_id is null
        and (to_jsonb(new) - 'source_set_id') = (to_jsonb(old) - 'source_set_id') then
        return new;
    end if;
    raise exception 'rep max records are append-only (% refused): record a new one', tg_op;
end;
$$;

create trigger rep_max_records_append_only before update or delete on public.rep_max_records
for each row execute function public.reject_rep_max_change();

-- ============================================================ cycles

create function public.require_microcycle() returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if new.microcycle_id is not null and not exists (
        select 1 from public.cycles as c where c.id = new.microcycle_id and c.level = 'micro'
    ) then
        raise exception 'cycle % is not a microcycle', new.microcycle_id using errcode = 'check_violation';
    end if;
    return new;
end;
$$;

create function public.keep_cycle_level() returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if new.level is distinct from old.level then
        raise exception 'the level of a cycle cannot change, create a new cycle';
    end if;
    return new;
end;
$$;

create trigger prescriptions_require_microcycle before insert or update of microcycle_id on public.prescriptions
for each row execute function public.require_microcycle();
create trigger workout_sessions_require_microcycle before insert or update of microcycle_id on public.workout_sessions
for each row execute function public.require_microcycle();
create trigger cycles_keep_level before update of level on public.cycles
for each row execute function public.keep_cycle_level();

-- ============================================================ linking (sets are the facts)

-- A workout's link to a routine session may be added, changed or removed at any
-- time. Its sets follow: each one fills the slot whose current exercise (on the
-- workout's date) it is, or none.
drop trigger workout_sessions_keep_plan_version on public.workout_sessions;
drop function public.keep_workout_plan_version();

-- The slot of a routine session that a set of exercise_id fills on day, if any.
create function public.slot_for(routine_session bigint, exercise bigint, day date) returns bigint
language sql stable set search_path = '' as $$
    select x.id from public.routine_exercises as x
    where x.routine_session_id = routine_session
        and exercise = coalesce((
            select a.exercise_id from public.slot_assignments as a
            where a.routine_exercise_id = x.id and a.effective_from <= day
            order by a.effective_from desc, a.id desc
            limit 1
        ), x.exercise_id)
    order by x.suggested_order nulls last, x.id
    limit 1;
$$;

-- Linked to a routine session, a workout takes that session's type.
create function public.follow_routine_session_type() returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if new.routine_session_id is not null
        and (tg_op = 'INSERT' or new.routine_session_id is distinct from old.routine_session_id) then
        select rs.session_type_id into new.session_type_id
        from public.routine_sessions as rs where rs.id = new.routine_session_id;
    end if;
    return new;
end;
$$;

create function public.rematch_sets_to_slots() returns trigger
language plpgsql
set search_path = ''
as $$
begin
    update public.sets as s
    set routine_exercise_id = public.slot_for(new.routine_session_id, s.exercise_id, new.session_date)
    where s.workout_session_id = new.id
        and s.routine_exercise_id is distinct from public.slot_for(new.routine_session_id, s.exercise_id, new.session_date);
    return null;
end;
$$;

create trigger workout_sessions_follow_routine_session before insert or update of routine_session_id
on public.workout_sessions
for each row execute function public.follow_routine_session_type();
create trigger workout_sessions_rematch_sets after update of routine_session_id, session_date
on public.workout_sessions
for each row execute function public.rematch_sets_to_slots();

-- A set's slot always belongs to its workout's routine session.
create function public.check_set_slot() returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if new.routine_exercise_id is not null and not exists (
        select 1 from public.routine_exercises as x
        inner join public.workout_sessions as w on w.routine_session_id = x.routine_session_id
        where x.id = new.routine_exercise_id and w.id = new.workout_session_id
    ) then
        raise exception 'slot % is not in the routine session of workout %', new.routine_exercise_id, new.workout_session_id
            using errcode = 'check_violation';
    end if;
    return new;
end;
$$;

create trigger sets_check_slot before insert or update of routine_exercise_id, workout_session_id on public.sets
for each row execute function public.check_set_slot();

-- Adds, changes or removes a workout's routine session (null removes it).
create function public.link_workout(workout_session_id bigint, routine_session_id bigint default null)
returns public.workout_sessions
language plpgsql
set search_path = ''
as $$
declare
    result public.workout_sessions;
begin
    update public.workout_sessions as w
    set routine_session_id = link_workout.routine_session_id
    where w.id = link_workout.workout_session_id
    returning * into result;
    if not found then
        raise exception 'unknown workout session %', workout_session_id using errcode = 'no_data_found';
    end if;
    return result;
end;
$$;

-- Turns a logged workout into a routine session: one slot per exercise, in the order
-- performed, with the workout's session type. Into a new routine (created with
-- routine_name), or a new version of an existing one that keeps its other
-- sessions (replacing a session of the same name). Then links the workout.
create function public.create_routine_from_session(
    workout_session_id bigint,
    routine_slug text,
    session_name text default null,
    routine_name text default null
) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
    w public.workout_sessions;
    type_slug text;
    ids jsonb;
    body jsonb;
    version public.routine_versions;
    rsession bigint;
begin
    select * into w from public.workout_sessions as x where x.id = create_routine_from_session.workout_session_id;
    if not found then
        raise exception 'unknown workout session %', workout_session_id using errcode = 'no_data_found';
    end if;
    select t.slug into type_slug from public.ref_session_types as t where t.id = w.session_type_id;
    session_name := coalesce(nullif(btrim(session_name), ''), type_slug);

    select jsonb_agg(x.exercise_id order by x.first_set) into ids
    from (
        select s.exercise_id, min(s.id) as first_set
        from public.sets as s where s.workout_session_id = w.id
        group by s.exercise_id
    ) as x;
    if ids is null then
        raise exception 'workout session % has no sets', w.id using errcode = 'no_data_found';
    end if;

    insert into public.routines (user_id, slug, name)
    values (w.user_id, routine_slug, coalesce(routine_name, initcap(replace(routine_slug, '_', ' '))))
    on conflict (user_id, slug) do nothing;

    select coalesce((
        select c.body from public.current_routines as c where c.user_id = w.user_id and c.slug = routine_slug
    ), '{"sessions": {}}'::jsonb) into body;
    body := jsonb_set(body, array['sessions', session_name],
        jsonb_build_object('exercise_ids', ids, 'type', type_slug));

    version := public.commit_routine_version(routine_slug, body,
        format('session %s from the workout of %s', session_name, w.session_date), w.user_id);

    select rs.id into rsession from public.routine_sessions as rs
    where rs.routine_version_id = version.id and rs.name = session_name;
    perform public.link_workout(w.id, rsession);

    return jsonb_build_object('routine', routine_slug, 'version_no', version.version_no,
        'routine_session', session_name, 'routine_session_id', rsession);
end;
$$;

-- ============================================================ log_workout

-- One call to log a workout: all of it is saved, or nothing.
--   performed_at     required, with a UTC offset. session_date is its date in the
--                    user's time zone.
--   routine_session  a session name of routine (the current version). The workout
--   + routine        takes its type, and each set fills its slot.
--   type             a session type slug, when there is no routine session.
--                    With neither, the type is full_body.
--   source           workout or set level, a ref_workout_sources slug; none = manual.
--   sets             exercise slugs, own or starter; also set_type, rpe, optional_metrics.
drop function public.log_workout(jsonb, boolean, uuid);
create function public.log_workout(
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
            insert into public.sets (user_id, workout_session_id, exercise_id, routine_exercise_id, source_id,
                set_type, set_number, side, reps, duration_s, distance_m, load_lb, load_type,
                actual_rpe, optional_metrics, notes)
            select workout_user, found_id, e.id,
                public.slot_for(rsession_id, e.id, day),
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

-- ============================================================ access

revoke execute on function
    public.setting_on(text), public.slot_for(bigint, bigint, date),
    public.commit_routine_version(text, jsonb, text, uuid),
    public.log_workout(jsonb, boolean, uuid),
    public.suggest_exercises(text, uuid, integer),
    public.link_workout(bigint, bigint),
    public.create_routine_from_session(bigint, text, text, text)
from public, anon;
grant execute on function
    public.setting_on(text), public.slot_for(bigint, bigint, date),
    public.commit_routine_version(text, jsonb, text, uuid),
    public.log_workout(jsonb, boolean, uuid),
    public.suggest_exercises(text, uuid, integer),
    public.link_workout(bigint, bigint),
    public.create_routine_from_session(bigint, text, text, text)
to authenticated;
