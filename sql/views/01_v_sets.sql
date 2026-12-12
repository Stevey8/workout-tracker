-- Sets with their exercise and implement, and loads in lb.
-- load_basis and implement_id are used as logged, without any default.
-- A bw load is an offset from an unknown bodyweight, so it has no load_lb.
create view v_sets with (security_invoker = true) as
select
    s.id,
    s.workout_id,
    s.exercise_id,
    e.name as exercise_name,
    e.category,
    e.unilateral,
    s.set_number,
    s.side,
    s.reps,
    s.seconds,
    s.distance_m,
    s.load,
    s.unit,
    s.load_basis,
    s.implement_id,
    i.base_weight_lb,
    l.load_lb,
    case s.load_basis
        when 'per_side' then 2 * l.load_lb + i.base_weight_lb  -- null if the base is unknown
        when 'per_hand' then
            case when s.side in ('left', 'right') or e.unilateral then 1 else 2 end * l.load_lb
        when 'total' then l.load_lb
    end as total_load_lb,
    s.rpe,
    s.notes,
    s.source,
    s.created_at
from sets as s
inner join exercises as e on s.exercise_id = e.id
left join implements as i on s.implement_id = i.id
cross join lateral (
    select
        case s.unit
            when 'lb' then s.load
            when 'kg' then s.load * 2.20462262185
        end as load_lb
) as l;
