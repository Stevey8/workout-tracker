-- Progress per exercise, implement and date. Volume only counts sets with a known total load,
-- and is null when there are none.
create view v_progress with (security_invoker = true) as
select
    s.exercise_id,
    s.exercise_name,
    s.implement_id,
    w.date,
    max(s.load_lb) as top_set_load_lb,
    sum(s.reps) as total_reps,
    sum(s.reps * s.total_load_lb) as volume_lb
from v_sets as s
inner join workouts as w on s.workout_id = w.id
group by s.exercise_id, s.exercise_name, s.implement_id, w.date;
