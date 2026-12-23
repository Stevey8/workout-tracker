-- Step 11 of 11: views. All security_invoker: each reads with the caller's rights.
--
--   current_routines           one row per routine: its latest version, with the
--                              version's started_on and last_used_on, derived
--   current_routine_exercises  each slot of the current version, with its exercise today
--   current_routine_sessions   each session of the current version, how often and when done
--   set_log                    one row per set, with everything around it
--   exercise_library           every exercise a user can use, with their own notes
--   exercise_links             each relationship read from both ends

-- started_on and last_used_on: the first and the latest date a workout linked to
-- the version was done. Empty until a workout is linked. They follow the sets, so
-- relinking an older workout can move them.
create view public.routine_version_dates with (security_invoker = true) as
select
    v.id as routine_version_id,
    min(w.session_date) as started_on,
    max(w.session_date) as last_used_on,
    count(w.id)::integer as workouts
from public.routine_versions as v
left join public.routine_sessions as rs on rs.routine_version_id = v.id
left join public.workout_sessions as w on w.routine_session_id = rs.id
group by v.id;

create view public.current_routines with (security_invoker = true) as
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
    -- The version in the shape commit_routine_version takes, so scripts can tell
    -- whether anything changed before they commit.
    (
        select jsonb_build_object('sessions', coalesce(jsonb_object_agg(s.name,
            jsonb_build_object('exercise_ids', (
                select coalesce(jsonb_agg(x.exercise_id order by x.suggested_order nulls last, x.id), '[]'::jsonb)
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
    'One row per routine: its latest version. sessions lists each session with its number of slots.';

-- exercise_id is the slot's current exercise: its latest assignment up to the
-- user's today, else its default.
create view public.current_routine_exercises with (security_invoker = true) as
select
    c.user_id,
    c.slug as routine_slug,
    c.version_no as routine_version,
    s.name as session_name,
    t.slug as session_type,
    x.suggested_order as position,
    e.id as exercise_id,
    e.slug as exercise_slug,
    e.name as exercise_name,
    e.log_format,
    e.laterality,
    e.is_composite,
    x.id as slot_id,
    x.exercise_id as default_exercise_id
from public.current_routines as c
inner join public.routine_sessions as s on s.routine_version_id = c.routine_version_id
inner join public.ref_session_types as t on t.id = s.session_type_id
inner join public.routine_exercises as x on x.routine_session_id = s.id
cross join lateral (
    select coalesce((
        select a.exercise_id from public.slot_assignments as a
        where a.routine_exercise_id = x.id and a.effective_from <= public.user_today(c.user_id)
        order by a.effective_from desc, a.id desc
        limit 1
    ), x.exercise_id) as exercise_id
) as cur
inner join public.exercises as e on e.id = cur.exercise_id;

comment on view public.current_routine_exercises is
    'One row per slot of each session of the current routine version, in order.';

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
        select string_agg(x.exercise_name, '; ' order by x.position)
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
    s.optional_metrics,
    s.routine_exercise_id as slot_id
from public.sets as s
inner join public.workout_sessions as w on w.id = s.workout_session_id
inner join public.exercises as e on e.id = s.exercise_id
inner join public.ref_session_types as t on t.id = w.session_type_id
left join public.routine_sessions as rs on rs.id = w.routine_session_id
left join public.routine_versions as v on v.id = rs.routine_version_id
left join public.routines as r on r.id = v.routine_id
left join public.ref_workout_sources as src on src.id = s.source_id;

-- The library as the signed-in user sees it: starters and their own exercises,
-- each with the standard description and cues plus the user's own notes and cues.
create view public.exercise_library with (security_invoker = true) as
select
    e.id as exercise_id,
    e.slug,
    e.name,
    e.user_id is null as is_starter,
    e.log_format,
    e.laterality,
    e.is_composite,
    e.description,
    e.cues,
    n.notes as my_notes,
    coalesce(n.cues, '{}') as my_cues
from public.exercises as e
left join public.exercise_notes as n on n.exercise_id = e.id and n.user_id = (select auth.uid());

comment on view public.exercise_library is
    'Every exercise the signed-in user can use, starters included, with their own notes.';

-- Each relationship from both ends. A progression row (from -> to) reads as
-- "to is a progression of from" and "from is a modification of to".
create view public.exercise_links with (security_invoker = true) as
select r.user_id, r.from_exercise_id as exercise_id, r.to_exercise_id as related_exercise_id,
    case r.relationship_type
        when 'progression' then 'progression'   -- related is the harder version
        when 'alternative' then 'alternative'
        when 'component' then 'component'       -- related is a part of exercise
    end as link,
    r.position
from public.exercise_relationships as r
union all
select r.user_id, r.to_exercise_id, r.from_exercise_id,
    case r.relationship_type
        when 'progression' then 'modification'  -- related is the easier version
        when 'alternative' then 'alternative'
        when 'component' then 'part_of'         -- exercise is a part of related
    end,
    r.position
from public.exercise_relationships as r;

comment on view public.exercise_links is
    'Each relationship read from both ends: progression / modification, alternative, component / part_of.';

revoke all on
    public.routine_version_dates, public.current_routines, public.current_routine_exercises,
    public.current_routine_sessions, public.set_log, public.exercise_library, public.exercise_links
from anon;
revoke insert, update, delete, truncate, references, trigger on
    public.routine_version_dates, public.current_routines, public.current_routine_exercises,
    public.current_routine_sessions, public.set_log, public.exercise_library, public.exercise_links
from authenticated;
