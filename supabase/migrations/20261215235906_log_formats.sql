-- Tracking profiles become log formats, keyed by their slug like every other
-- lookup table:
--   ref_tracking_profiles (id bigint, slug)  ->  ref_log_formats (id text)
--   exercises.tracking_profile_id (bigint)   ->  exercises.log_format (text)
--   check_set_against_profile()              ->  check_set_against_log_format()
-- Existing exercises keep their format.

-- 1. The table and its slug key.
alter table public.ref_tracking_profiles rename to ref_log_formats;

alter table public.exercises add column log_format text;

update public.exercises as e
set log_format = f.slug
from public.ref_log_formats as f
where f.id = e.tracking_profile_id;

alter table public.exercises alter column log_format set not null;
alter table public.exercises drop column tracking_profile_id;

alter table public.ref_log_formats drop column id;
alter table public.ref_log_formats rename column slug to id;
alter table public.ref_log_formats drop constraint ref_tracking_profiles_slug_key;
alter table public.ref_log_formats add constraint ref_log_formats_pkey primary key (id);

comment on table public.ref_log_formats is
    'What a set of an exercise records. A new format over existing metrics is a new row, no code change.';

-- 2. The foreign key, which follows a rename like the other lookups.
alter table public.exercises
    add constraint exercises_log_format_fkey
    foreign key (log_format) references public.ref_log_formats (id)
    on update cascade on delete restrict;

-- 3. Validation, reworded and looking the format up by its new key.
create or replace function public.check_metric(
    metric text,
    mode public.metric_mode,
    present boolean,
    profile text
) returns void
language plpgsql
immutable
set search_path = ''
as $$
begin
    if mode = 'required' and not present then
        raise exception '% is required for exercises logged as %', metric, profile
            using errcode = 'check_violation';
    elsif mode = 'none' and present then
        raise exception '% is not recorded for exercises logged as %', metric, profile
            using errcode = 'check_violation';
    end if;
end;
$$;

drop trigger sets_check_profile on public.sets;
drop function public.check_set_against_profile();

-- Checks a set against its load type and its exercise's log format. Generic:
-- no rule names an exercise, a format or a load type. Load counts as present when
-- load_type is set, so a band without a known resistance is loaded.
create function public.check_set_against_log_format() returns trigger
language plpgsql
set search_path = ''
as $$
declare
    format public.ref_log_formats;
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

    perform public.check_metric('reps', format.reps_mode, new.reps is not null, format.id);
    perform public.check_metric('duration_s', format.duration_mode, new.duration_s is not null, format.id);
    perform public.check_metric('distance_m', format.distance_mode, new.distance_m is not null, format.id);
    perform public.check_metric('load', format.load_mode, new.load_type is not null, format.id);
    return new;
end;
$$;

create trigger sets_check_log_format
before insert or update on public.sets
for each row execute function public.check_set_against_log_format();
