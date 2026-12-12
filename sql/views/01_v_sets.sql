-- Sets with their exercise and implement, and loads in lb.
-- A set without its own load_basis or implement uses the exercise's default.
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
    b.load_basis,
    i.id as implement_id,
    i.base_weight_lb,
    l.load_lb,
    case b.load_basis
        when 'per_side' then 2 * l.load_lb + i.base_weight_lb  -- null if the base is unknown
        when 'per_hand' then l.load_lb
        when 'total' then l.load_lb
    end as total_load_lb,
    s.rpe,
    s.notes,
    s.source,
    s.created_at
from sets as s
inner join exercises as e on s.exercise_id = e.id
inner join implements as i on coalesce(s.implement_id, e.default_implement) = i.id
cross join lateral (
    select coalesce(s.load_basis, e.load_basis) as load_basis
) as b
cross join lateral (
    select
        case s.unit
            when 'lb' then s.load
            when 'kg' then s.load * 2.20462262185
        end as load_lb
) as l;
