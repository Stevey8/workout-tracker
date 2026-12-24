-- Routine schedules: when a user plans to do a routine's sessions.
--
-- A routine says what the sessions are; a schedule says when, for one period (a
-- week, a 3-day block, a month). The plan is a JSON document of any shape, since
-- people plan in different ways: fixed weekdays, an n-day cycle, a checklist of how
-- many times each session should be done. The one rule: a session is named with a
-- "session" key, anywhere in the document, and the name must be a session of the
-- routine's current version when the plan is saved.
--
-- Schedules sit outside routine versions: changing one never makes a version. Each
-- period is one row, edited in place. Periods of one routine never overlap; different
-- routines' periods may.

create table public.routine_schedules (
    id bigint generated always as identity primary key,
    user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    routine_id bigint not null,
    starts_on date not null,
    ends_on date not null,
    plan jsonb not null,
    notes text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint routine_schedules_dates_check check (ends_on >= starts_on),
    constraint routine_schedules_plan_check check (jsonb_typeof(plan) = 'object'),
    constraint routine_schedules_routine_id_user_id_fkey foreign key (routine_id, user_id)
        references public.routines (id, user_id) on delete cascade,
    constraint routine_schedules_no_overlap exclude using gist (
        routine_id with =,
        daterange(starts_on, ends_on, '[]') with &&
    )
);

create index routine_schedules_user_id_starts_on_idx on public.routine_schedules (user_id, starts_on);

create trigger routine_schedules_set_updated_at before update on public.routine_schedules
for each row execute function public.set_updated_at();

-- ------------------------------------------------ session names

-- Every "session" value in a plan, wherever it is.
create function public.plan_session_names(plan jsonb) returns setof jsonb
language sql immutable
set search_path = ''
as $$
    select v from jsonb_path_query(plan, 'strict $.**.session') as v
$$;

-- Each "session" must name a session of the routine's current version. Checked
-- when the plan is saved or changed, not when only the dates or notes change, so
-- a past period stays valid after the routine moves on.
create function public.check_schedule_sessions() returns trigger
language plpgsql
set search_path = ''
as $$
declare
    current_names text[];
    unknown text[];
begin
    if tg_op = 'UPDATE' and new.plan is not distinct from old.plan then
        return new;
    end if;

    if exists (select 1 from public.plan_session_names(new.plan) as v where jsonb_typeof(v) <> 'string') then
        raise exception 'every "session" in a plan must be a session name, as a string'
            using errcode = 'invalid_parameter_value';
    end if;

    select array_agg(s.name order by s.name) into current_names
    from public.routine_sessions as s
    where s.routine_version_id = (
        select v.id from public.routine_versions as v
        where v.routine_id = new.routine_id
        order by v.version_no desc
        limit 1
    );

    select array_agg(distinct v #>> '{}' order by v #>> '{}') into unknown
    from public.plan_session_names(new.plan) as v
    where (v #>> '{}') <> all (coalesce(current_names, '{}'));
    if unknown is not null then
        raise exception 'unknown sessions: % (the routine''s current sessions are %)',
            unknown, coalesce(current_names, '{}')
            using errcode = 'foreign_key_violation';
    end if;
    return new;
end;
$$;

create trigger routine_schedules_check_sessions before insert or update on public.routine_schedules
for each row execute function public.check_schedule_sessions();

-- ------------------------------------------------ save

-- Saves the schedule for the period starting on starts_on: a new one, or the one
-- already starting that day, replaced. Overlapping another period of the same
-- routine is an error that names it.
create function public.save_routine_schedule(
    routine_slug text,
    starts_on date,
    ends_on date,
    plan jsonb,
    notes text default null,
    routine_user uuid default auth.uid()
) returns public.routine_schedules
language plpgsql
set search_path = ''
as $$
declare
    target public.routines;
    clash public.routine_schedules;
    result public.routine_schedules;
begin
    if routine_user is null then
        raise exception 'no routine user: sign in, or pass routine_user'
            using errcode = 'invalid_parameter_value';
    end if;

    -- Locking the routine serializes saves, so the overlap check below holds.
    select * into target from public.routines as r
    where r.slug = routine_slug and r.user_id = routine_user
    for update;
    if not found then
        raise exception 'unknown routine %', routine_slug using errcode = 'no_data_found';
    end if;

    if save_routine_schedule.ends_on < save_routine_schedule.starts_on then
        raise exception 'a period ends on or after its start (% to %)',
            save_routine_schedule.starts_on, save_routine_schedule.ends_on
            using errcode = 'check_violation';
    end if;

    select * into clash from public.routine_schedules as s
    where s.routine_id = target.id
        and s.starts_on <> save_routine_schedule.starts_on
        and daterange(s.starts_on, s.ends_on, '[]')
            && daterange(save_routine_schedule.starts_on, save_routine_schedule.ends_on, '[]')
    order by s.starts_on
    limit 1;
    if found then
        raise exception 'overlaps the % schedule for % to %', routine_slug, clash.starts_on, clash.ends_on
            using errcode = 'exclusion_violation';
    end if;

    update public.routine_schedules as s
    set ends_on = save_routine_schedule.ends_on,
        plan = save_routine_schedule.plan,
        notes = save_routine_schedule.notes
    where s.routine_id = target.id and s.starts_on = save_routine_schedule.starts_on
    returning * into result;

    if not found then
        insert into public.routine_schedules (user_id, routine_id, starts_on, ends_on, plan, notes)
        values (target.user_id, target.id, save_routine_schedule.starts_on,
            save_routine_schedule.ends_on, save_routine_schedule.plan, save_routine_schedule.notes)
        returning * into result;
    end if;
    return result;
end;
$$;

-- ------------------------------------------------ progress

-- Each schedule with what was done in its period: the routine's workouts, any
-- version, by date. Comparing the two is left to the reader (usually the agent),
-- since only it knows what a plan's shape means.
create view public.routine_schedule_progress with (security_invoker = true) as
select
    s.id,
    s.user_id,
    r.slug as routine_slug,
    r.name as routine_name,
    s.starts_on,
    s.ends_on,
    s.plan,
    s.notes,
    (
        select coalesce(jsonb_agg(jsonb_build_object(
            'date', w.session_date, 'session', rs.name, 'external_id', w.external_id
        ) order by w.session_date, w.performed_at, w.id), '[]'::jsonb)
        from public.workout_sessions as w
        inner join public.routine_sessions as rs on rs.id = w.routine_session_id
        inner join public.routine_versions as v on v.id = rs.routine_version_id
        where v.routine_id = s.routine_id
            and w.session_date between s.starts_on and s.ends_on
    ) as done,
    s.routine_id,
    s.updated_at
from public.routine_schedules as s
inner join public.routines as r on r.id = s.routine_id;

-- ------------------------------------------------ access

alter table public.routine_schedules enable row level security;
create policy "owners only" on public.routine_schedules for all to authenticated
    using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

revoke truncate, references, trigger on public.routine_schedules from authenticated;
revoke all on public.routine_schedule_progress from anon;
revoke truncate, references, trigger on public.routine_schedule_progress from authenticated;

revoke execute on function
    public.plan_session_names(jsonb),
    public.save_routine_schedule(text, date, date, jsonb, text, uuid)
from public, anon;
grant execute on function
    public.plan_session_names(jsonb),
    public.save_routine_schedule(text, date, date, jsonb, text, uuid)
to authenticated;

-- ------------------------------------------------ comments

comment on table public.routine_schedules is
    'When a routine''s sessions are planned, for one period. The plan is a document of any shape; '
    'each "session" in it names a session of the routine''s current version. Not versioned: edited in place.';
comment on column public.routine_schedules.routine_id is
    'The routine planned. A user may follow several routines in the same period.';
comment on column public.routine_schedules.starts_on is 'The first day of the period.';
comment on column public.routine_schedules.ends_on is
    'The last day of the period. Periods of one routine never overlap.';
comment on column public.routine_schedules.plan is
    'The plan, as JSON of any shape: fixed weekdays, an n-day cycle, a checklist, or anything else. '
    'Sessions are named with a "session" key; other keys, such as "time", are free.';
comment on column public.routine_schedules.notes is 'Anything about this period, such as a trip or a deload.';
comment on view public.routine_schedule_progress is
    'Each schedule with the workouts done in its period that followed the routine: date, session and external_id.';
