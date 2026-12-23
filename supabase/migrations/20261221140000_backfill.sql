-- Step 5 of 11: backfill. Changes data.
--
-- Fills the new tables and columns from the old ones. Stops with an error, saving
-- nothing, if a row cannot be matched. Step 10 drops the old columns afterwards.
--
-- Two lists below come from the read-only check of the hosted database:
--   session_key_map   old session keys that are not a starter slug, and their type
--   starter_merges    a user's exercises that are the same movement as a starter
--                     under another slug (same-slug duplicates merge on their own)

-- ============================================================ reusable merges
-- Also for later starter additions: a migration that adds a starter whose slug a
-- user already has merges that user's row into it. Owner only: not granted.

-- Moves everything that points at a user's exercise to a starter, keeps the user's
-- description and cues as their exercise_notes, and deletes the user's row.
create function public.merge_into_starter(own_exercise_id bigint, starter_id bigint) returns void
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
    update public.slot_assignments set exercise_id = starter.id where exercise_id = own.id;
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

-- Moves a user's session type onto a starter and deletes the user's row.
create function public.merge_session_type_into_starter(own_type_id bigint, starter_type_id bigint) returns void
language plpgsql
set search_path = ''
as $$
begin
    if not exists (select 1 from public.ref_session_types as t where t.id = own_type_id and t.user_id is not null) then
        raise exception 'session type % is not a user''s own', own_type_id;
    end if;
    if not exists (select 1 from public.ref_session_types as t where t.id = starter_type_id and t.user_id is null) then
        raise exception 'session type % is not a starter', starter_type_id;
    end if;
    perform set_config('tracker.maintenance', 'on', true);
    update public.workout_sessions set session_type_id = starter_type_id where session_type_id = own_type_id;
    update public.routine_sessions set session_type_id = starter_type_id where session_type_id = own_type_id;
    delete from public.ref_session_types as t where t.id = own_type_id;
    perform set_config('tracker.maintenance', 'off', true);
end;
$$;

revoke execute on function
    public.merge_into_starter(bigint, bigint), public.merge_session_type_into_starter(bigint, bigint)
from public, anon, authenticated;

-- ============================================================ the lists

create temp table session_key_map (
    key text primary key,
    type_slug text not null check (type_slug ~ '^[a-z0-9_]+$'),  -- a starter, or a new type of the user's own
    type_name text,                                               -- for a new type
    category text check (category in ('strength', 'power', 'cardio', 'mobility'))
);
-- A key equal to a starter slug (core, plyo, upper) needs no row. Decided 2026-12-22
-- from the hosted check; conditioning is the example data's (dry run).
insert into session_key_map (key, type_slug, type_name, category) values
    ('leg', 'lower', null, null),
    ('arm_care', 'arm', null, null),
    ('spinal_leg_conditioning', 'mobility_stretch', null, null),
    ('conditioning', 'conditioning', 'Conditioning', 'cardio');

create temp table starter_merges (
    own_slug text primary key,
    starter_slug text not null
);
-- Decided 2026-12-22 from the hosted check:
insert into starter_merges (own_slug, starter_slug) values
    ('squat', 'back_squat');

-- ============================================================ backfill

do $$
declare
    n bigint;
    missing text;
    pair record;
begin
    -- 1. Session types. Every key each user has used, in a routine body or on a
    --    workout, maps to a starter or to a type of their own. No guessing.
    create temp table key_type as
    select k.user_id, k.key, coalesce(m.type_slug, k.key) as type_slug, m.type_name, m.category
    from (
        select v.user_id, s.key
        from public.routine_versions as v
        cross join lateral jsonb_each(v.body -> 'sessions') as s
        union
        select w.user_id, w.session_key from public.workout_sessions as w where w.session_key is not null
    ) as k
    left join pg_temp.session_key_map as m on m.key = k.key;

    select string_agg(distinct kt.key, ', ') into missing
    from pg_temp.key_type as kt
    where kt.type_name is null
        and not exists (select 1 from public.ref_session_types as t where t.user_id is null and t.slug = kt.type_slug);
    if missing is not null then
        raise exception 'session keys with no type: % (add them to session_key_map)', missing;
    end if;

    insert into public.ref_session_types (user_id, slug, name, category)
    select distinct kt.user_id, kt.type_slug, kt.type_name, kt.category
    from pg_temp.key_type as kt
    where kt.type_name is not null
        and not exists (select 1 from public.ref_session_types as t where t.user_id is null and t.slug = kt.type_slug)
    on conflict (user_id, slug) do nothing;

    alter table pg_temp.key_type add column type_id bigint;
    update pg_temp.key_type as kt set type_id = (
        select t.id from public.ref_session_types as t
        where t.slug = kt.type_slug and (t.user_id = kt.user_id or t.user_id is null)
        order by t.user_id nulls last limit 1
    );

    -- 2. Routine sessions and their slots, from each version's body.
    insert into public.routine_sessions (user_id, routine_version_id, session_type_id, name, notes)
    select v.user_id, v.id, kt.type_id, s.key, s.value ->> 'notes'
    from public.routine_versions as v
    cross join lateral jsonb_each(v.body -> 'sessions') as s
    inner join pg_temp.key_type as kt on kt.user_id = v.user_id and kt.key = s.key;

    insert into public.routine_exercises (user_id, routine_session_id, exercise_id, suggested_order)
    select rs.user_id, rs.id, x.exercise_id::bigint, x.position
    from public.routine_sessions as rs
    inner join public.routine_versions as v on v.id = rs.routine_version_id
    cross join lateral jsonb_array_elements_text(v.body -> 'sessions' -> rs.name -> 'exercise_ids')
        with ordinality as x (exercise_id, position);

    -- 3. Workouts: type, routine session (of the version they were stamped with), date.
    update public.workout_sessions as w set session_type_id = kt.type_id
    from pg_temp.key_type as kt
    where kt.user_id = w.user_id and kt.key = w.session_key;

    update public.workout_sessions as w
    set session_type_id = (select t.id from public.ref_session_types as t where t.user_id is null and t.slug = 'full_body')
    where w.session_type_id is null;
    get diagnostics n = row_count;
    if n > 0 then
        raise notice '% workouts had no session: typed full_body, retype them if needed', n;
    end if;

    update public.workout_sessions as w set routine_session_id = rs.id
    from public.routine_sessions as rs
    where rs.routine_version_id = w.plan_version_id and rs.name = w.session_key;

    select count(*) into n from public.workout_sessions
    where plan_version_id is not null and routine_session_id is null;
    if n > 0 then
        raise exception '% workouts have a plan version whose body lacks their session', n;
    end if;

    update public.workout_sessions as w
    set session_date = (coalesce(w.performed_at, w.created_at) at time zone public.user_time_zone(w.user_id))::date;

    select count(*) into n from public.workout_sessions where performed_at is null;
    if n > 0 then
        raise notice '% workouts had no performed_at: session_date taken from created_at, check them', n;
    end if;

    -- 4. Sets: the source moves down from the workout (manual -> null), and each
    --    set whose exercise is in its routine session gets that slot.
    update public.sets as s set source_id = r.id
    from public.workout_sessions as w
    inner join public.ref_workout_sources as r on r.slug = w.source
    where w.id = s.workout_session_id and w.source <> 'manual';

    update public.sets as s set routine_exercise_id = re.id
    from public.workout_sessions as w
    inner join public.routine_exercises as re on re.routine_session_id = w.routine_session_id
    where w.id = s.workout_session_id and re.exercise_id = s.exercise_id;

    -- 5. Composites: today the 'routine' log format, which records the same fields
    --    as bodyweight_reps. Step 10 deletes the 'routine' format.
    update public.exercises
    set is_composite = true, log_format = 'bodyweight_reps'
    where log_format = 'routine';

    -- 6. Relationships. A modification row becomes a progression read the other
    --    way (B is an easier version of A = A is a progression of B). An alternative
    --    is stored once, smaller id first. Rows repeated by either change go.
    delete from public.exercise_relationships as r
    using public.exercise_relationships as o
    where r.relationship_type = 'modification' and o.relationship_type = 'progression'
        and o.user_id is not distinct from r.user_id
        and o.from_exercise_id = r.to_exercise_id and o.to_exercise_id = r.from_exercise_id;
    update public.exercise_relationships
    set relationship_type = 'progression',
        from_exercise_id = to_exercise_id, to_exercise_id = from_exercise_id
    where relationship_type = 'modification';

    delete from public.exercise_relationships as r
    using public.exercise_relationships as o
    where r.relationship_type = 'alternative' and o.relationship_type = 'alternative'
        and o.user_id is not distinct from r.user_id
        and r.from_exercise_id > r.to_exercise_id
        and o.from_exercise_id = r.to_exercise_id and o.to_exercise_id = r.from_exercise_id;
    update public.exercise_relationships
    set from_exercise_id = to_exercise_id, to_exercise_id = from_exercise_id
    where relationship_type = 'alternative' and from_exercise_id > to_exercise_id;

    -- 7. A user's exercises that duplicate a starter: the same slug, or listed in
    --    starter_merges. Their text moves to exercise_notes; their rows go.
    for pair in
        select own.id as own_id, st.id as starter_id, own.slug as own_slug, st.slug as starter_slug
        from public.exercises as own
        inner join public.exercises as st on st.user_id is null
        left join pg_temp.starter_merges as m on m.own_slug = own.slug
        where own.user_id is not null and st.slug = coalesce(m.starter_slug, own.slug)
    loop
        perform public.merge_into_starter(pair.own_id, pair.starter_id);
        raise notice 'merged % into starter %', pair.own_slug, pair.starter_slug;
    end loop;
end;
$$;

drop table pg_temp.key_type, pg_temp.session_key_map, pg_temp.starter_merges;

-- Check the deferred foreign keys now, so a bad row fails this step.
set constraints all immediate;
