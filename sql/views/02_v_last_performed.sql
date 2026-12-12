-- The last time each exercise was done with each implement, one row per set.
-- Done means that the workout has a set for it, so a partial workout only counts
-- for the exercises it has. Skipped workouts never count.
create view v_last_performed with (security_invoker = true) as
with ranked as (
    select
        s.*,
        w.date,
        w.session_id,
        w.status,
        rank() over (
            partition by s.exercise_id, s.implement_id
            order by w.date desc, w.id desc
        ) as recency
    from v_sets as s
    inner join workouts as w on s.workout_id = w.id
    where w.status <> 'skipped'
)

select
    exercise_id,
    exercise_name,
    implement_id,
    date,
    session_id,
    workout_id,
    status,
    id as set_id,
    set_number,
    side,
    reps,
    seconds,
    distance_m,
    load,
    unit,
    load_basis,
    load_lb,
    total_load_lb,
    rpe,
    notes
from ranked
where recency = 1;
