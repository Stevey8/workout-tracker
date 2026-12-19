-- Two rules instead of four modes and a flag. What is accepted does not change.
--
--   1. A set has at least one of the measures of its format, and no others.
--      "At least one" is sets_has_measure, as before.
--   2. Load is required, optional or none. Required means load_type is there; how
--      heavy it was (load_lb) may always be unknown.

alter table public.ref_log_formats add column measures text[];
update public.ref_log_formats set measures = array_remove(array[
    case when reps_mode <> 'none' then 'reps' end,
    case when duration_mode <> 'none' then 'duration_s' end,
    case when distance_mode <> 'none' then 'distance_m' end
], null);
alter table public.ref_log_formats
    alter column measures set not null,
    add constraint ref_log_formats_measures_check check (
        cardinality(measures) > 0 and measures <@ array['reps', 'duration_s', 'distance_m']
    ),
    drop column reps_mode,
    drop column duration_mode,
    drop column distance_mode;
alter table public.ref_log_formats rename column load_mode to load;

comment on column public.ref_log_formats.measures is
    'Columns of sets this format records: at least one of them, and no others.';
comment on column public.ref_log_formats.load is
    'Whether a set names its load_type. load_lb may be null either way: weight not known.';

-- True for every load type by now, so it no longer decided anything.
alter table public.ref_load_types drop column load_lb_optional;

create or replace function public.check_set_against_log_format() returns trigger
language plpgsql
set search_path = ''
as $$
declare
    format public.ref_log_formats;
    laterality public.ref_laterality_types;
    extra text;
begin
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

    select string_agg(m.measure, ', ') into extra
    from (values
        ('reps', new.reps is not null),
        ('duration_s', new.duration_s is not null),
        ('distance_m', new.distance_m is not null)
    ) as m (measure, present)
    where m.present and m.measure <> all (format.measures);
    if extra is not null then
        raise exception '% is not recorded for exercises logged as %', extra, format.id
            using errcode = 'check_violation';
    end if;

    perform public.check_metric('load', format.load, new.load_type is not null, format.id);
    perform public.check_metric('side', laterality.side_mode, new.side is not null, laterality.id);
    return new;
end;
$$;
