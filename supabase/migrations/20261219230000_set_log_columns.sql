-- A workout is something that was done, so it has no planned date. What comes next
-- is the plan's job. The column was never filled.
--
-- set_log also gets its side next to the exercise. A view cannot reorder its
-- columns in place, so it is dropped and created again.
drop view public.set_log;

alter table public.workouts drop column scheduled_for;

create view public.set_log with (security_invoker = true) as
select
    s.owner_id,
    w.id as workout_id,
    w.performed_at,
    w.source,
    p.slug as plan_slug,
    v.version as plan_version,
    w.session_key,
    e.id as exercise_id,
    e.slug as exercise_slug,
    e.name as exercise_name,
    s.side,
    s.id as set_id,
    s.set_number,
    s.reps,
    s.duration_s,
    s.distance_m,
    s.load_lb,
    s.load_type,
    s.notes
from public.sets as s
inner join public.workouts as w on w.id = s.workout_id
inner join public.exercises as e on e.id = s.exercise_id
left join public.plan_versions as v on v.id = w.plan_version_id
left join public.plans as p on p.id = v.plan_id;

-- The same access as before: a new view starts from the default grants.
revoke all on public.set_log from anon;
revoke truncate, references, trigger on public.set_log from authenticated;
