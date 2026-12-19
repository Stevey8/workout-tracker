-- Plans readable at a glance: when a plan began, what its sessions are and when each
-- was last done. The views are dropped and created again to put the readable
-- columns first; the ids and the body, which functions use, go last.

alter table public.plans add column started_on date;

comment on column public.plans.slug is 'Permanent name, used in scripts and functions.';
comment on column public.plans.name is 'Display name, editable any time.';
comment on column public.plans.started_on is
    'First day the plan was followed. Not the day it was entered, which is created_at.';

drop view public.current_plan_exercises;
drop view public.current_plans;

create view public.current_plans with (security_invoker = true) as
select distinct on (p.id)
    p.owner_id,
    p.slug,
    p.name,
    p.started_on,
    v.version,
    v.change_note,
    v.created_at as committed_at,
    (
        select string_agg(format('%s (%s)', s.key, jsonb_array_length(s.value -> 'exercise_ids')), ', ' order by s.key)
        from jsonb_each(v.body -> 'sessions') as s
    ) as sessions,
    p.id as plan_id,
    v.id as plan_version_id,
    v.body
from public.plans as p
inner join public.plan_versions as v on v.plan_id = p.id
order by p.id, v.version desc;

comment on view public.current_plans is
    'One row per plan: its latest version. sessions lists each session with its number of exercises.';

create view public.current_plan_exercises with (security_invoker = true) as
select
    c.owner_id,
    c.slug as plan_slug,
    c.version as plan_version,
    s.key as session_key,
    x.position::integer as position,
    e.id as exercise_id,
    e.slug as exercise_slug,
    e.name as exercise_name,
    e.log_format,
    e.laterality
from public.current_plans as c
cross join lateral jsonb_each(c.body -> 'sessions') as s
cross join lateral jsonb_array_elements_text(s.value -> 'exercise_ids') with ordinality as x (exercise_id, position)
inner join public.exercises as e on e.id = x.exercise_id::bigint;

comment on view public.current_plan_exercises is
    'One row per exercise of each session of the current plan, in order.';

create view public.current_plan_sessions with (security_invoker = true) as
select
    c.owner_id,
    c.slug as plan_slug,
    c.version as plan_version,
    s.key as session_key,
    jsonb_array_length(s.value -> 'exercise_ids') as exercises,
    done.last_performed_at,
    coalesce(done.times, 0) as times_done,
    (
        select string_agg(x.exercise_name, '; ' order by x.position)
        from public.current_plan_exercises as x
        where x.owner_id = c.owner_id and x.plan_slug = c.slug and x.session_key = s.key
    ) as exercise_names
from public.current_plans as c
cross join lateral jsonb_each(c.body -> 'sessions') as s
left join lateral (
    -- Under any version of the plan: changing one session does not reset the others.
    select max(w.performed_at) as last_performed_at, count(*)::integer as times
    from public.workouts as w
    inner join public.plan_versions as v on v.id = w.plan_version_id
    where v.plan_id = c.plan_id and w.session_key = s.key
) as done on true;

comment on view public.current_plan_sessions is
    'One row per session of the current plan: what is in it, how often and when it was last done.';

revoke all on public.current_plans, public.current_plan_exercises, public.current_plan_sessions from anon;
revoke truncate, references, trigger on
    public.current_plans, public.current_plan_exercises, public.current_plan_sessions
from authenticated;
