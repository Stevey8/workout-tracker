-- Which side a set was done on. A set of a per_side exercise is one row per side,
-- and both rows share the set_number: three sets are 1 to 3, left and right.
-- For every other laterality side is null: it does not apply.

-- Whether side is recorded is data, like the metrics of a log format.
alter table public.ref_laterality_types
    add column side_mode public.metric_mode not null default 'none';

update public.ref_laterality_types set
    side_mode = 'required',
    description = 'Each side is worked on its own: 2 target sets are 2 per side, logged as 4 rows, sets 1 and 2 of each side'
where id = 'per_side';

alter table public.sets
    add column side text constraint sets_side_check check (side in ('left', 'right')),
    drop constraint sets_workout_id_exercise_id_set_number_key,
    -- Two sets without a side still collide on the same set_number.
    add constraint sets_workout_exercise_number_side_key
        unique nulls not distinct (workout_id, exercise_id, set_number, side);

comment on column public.sets.side is
    'left or right for a per_side exercise, else null (ref_laterality_types.side_mode).';
comment on column public.sets.set_number is
    'Counts the sets of the exercise in the workout. The two sides of a per_side set share it.';

-- As before, plus the side against the laterality of the exercise.
create or replace function public.check_set_against_log_format() returns trigger
language plpgsql
set search_path = ''
as $$
declare
    format public.ref_log_formats;
    laterality public.ref_laterality_types;
begin
    if new.load_type is not null and new.load_lb is null and not exists (
        select 1 from public.ref_load_types as t
        where t.id = new.load_type and t.load_lb_optional
    ) then
        raise exception 'load_lb is required for load type %', new.load_type
            using errcode = 'check_violation';
    end if;

    select f.* into format
    from public.exercises as e
    inner join public.ref_log_formats as f on f.id = e.log_format
    where e.id = new.exercise_id;
    if not found then
        return new;  -- the foreign key reports the unknown exercise
    end if;

    select l.* into laterality
    from public.exercises as e
    inner join public.ref_laterality_types as l on l.id = e.laterality
    where e.id = new.exercise_id;

    perform public.check_metric('reps', format.reps_mode, new.reps is not null, format.id);
    perform public.check_metric('duration_s', format.duration_mode, new.duration_s is not null, format.id);
    perform public.check_metric('distance_m', format.distance_mode, new.distance_m is not null, format.id);
    perform public.check_metric('load', format.load_mode, new.load_type is not null, format.id);
    perform public.check_metric('side', laterality.side_mode, new.side is not null, laterality.id);
    return new;
end;
$$;

-- side goes last: a view can only gain columns at the end.
create or replace view public.set_log with (security_invoker = true) as
select
    s.owner_id,
    w.id as workout_id,
    w.performed_at,
    w.scheduled_for,
    w.source,
    p.slug as plan_slug,
    v.version as plan_version,
    w.session_key,
    e.id as exercise_id,
    e.slug as exercise_slug,
    e.name as exercise_name,
    s.id as set_id,
    s.set_number,
    s.reps,
    s.duration_s,
    s.distance_m,
    s.load_lb,
    s.load_type,
    s.notes,
    s.side
from public.sets as s
inner join public.workouts as w on w.id = s.workout_id
inner join public.exercises as e on e.id = s.exercise_id
left join public.plan_versions as v on v.id = w.plan_version_id
left join public.plans as p on p.id = v.plan_id;
