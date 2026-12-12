-- The latest workout of each session_id, one row per set.
-- A workout without sets gives one row with null set columns.
create view v_last_session with (security_invoker = true) as
with latest as (
    select distinct on (session_id)
        id,
        session_id,
        date,
        plan_id,
        status,
        notes
    from workouts
    order by session_id asc, date desc
)

select
    w.session_id,
    w.id as workout_id,
    w.date,
    w.plan_id,
    w.status,
    w.notes as workout_notes,
    s.id as set_id,
    s.exercise_id,
    s.exercise_name,
    s.set_number,
    s.side,
    s.reps,
    s.seconds,
    s.distance_m,
    s.load,
    s.unit,
    s.load_basis,
    s.implement_id,
    s.load_lb,
    s.total_load_lb,
    s.rpe,
    s.notes as set_notes
from latest as w
left join v_sets as s on w.id = s.workout_id;
