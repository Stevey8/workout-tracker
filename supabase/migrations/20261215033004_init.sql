-- Workout tracker v1.
-- Exercise library (+ log formats, relations) -> plan -> workouts -> post-workout log.
-- Only the ref_ tables get rows here, as reference data. Every other table starts empty.
--
-- Multi-user: every row outside the ref_ tables belongs to one user (owner_id, a
-- Supabase Auth user). Row level security shows each user only their own rows, and
-- composite foreign keys (id, owner_id) keep a row from pointing at another user's
-- rows, which RLS alone would not stop. The ref_ tables are shared and read-only.


-- =============================================================================
-- Types
-- =============================================================================

create type public.metric_mode as enum ('required', 'optional', 'none');


-- =============================================================================
-- Lookup lists (ref_): categories kept as rows, so values can be added, renamed or
-- removed without a migration. A rename cascades to the rows that use it; a
-- value still in use cannot be deleted.
-- =============================================================================

create table public.ref_load_types (
    id text primary key,
    description text,
    load_lb_optional boolean not null default false
);

comment on column public.ref_load_types.load_lb_optional is
    'A set of this type may leave load_lb null, as a band of unknown resistance.';

insert into public.ref_load_types (id, description) values
    ('barbell', 'Includes the bar'),
    ('ez_bar', 'Includes the bar'),
    ('trap_bar', 'Includes the bar'),
    ('dumbbell_single', null),
    ('dumbbell_pair', 'load_lb counts both dumbbells'),
    ('kettlebell_single', null),
    ('kettlebell_pair', 'load_lb counts both kettlebells'),
    ('cable', null),
    ('machine', 'Negative load_lb for an assisting machine'),
    ('plate', null),
    ('weighted_vest_or_belt', null),
    ('band', 'load_lb is the resistance when known, else null');

update public.ref_load_types set load_lb_optional = true where id = 'band';

create table public.ref_laterality_types (
    id text primary key,
    description text
);

insert into public.ref_laterality_types (id, description) values
    ('bilateral', 'Both sides work together, as in a squat or bench press'),
    ('per_side', 'Each side is worked on its own: 2 target sets are 2 per side, logged as 4 sets'),
    ('alternate_side', 'Sides alternate within a set: reps are the total, so 12 reps are 6 per side');

create table public.ref_relation_types (
    id text primary key,
    description text
);

insert into public.ref_relation_types (id, description) values
    ('progression', 'to is a harder next step of from'),
    ('modification', 'to is an easier or adjusted version of from'),
    ('alternative', 'Any other exercise, in either direction');

create table public.ref_workout_sources (
    id text primary key,
    description text
);

insert into public.ref_workout_sources (id, description) values
    ('manual', 'Entered by hand or by a script'),
    ('apple_health', 'Imported from Apple Health; external_id holds its identifier');


-- =============================================================================
-- Log formats: what a set of an exercise records. Values live on sets.
-- =============================================================================

create table public.ref_log_formats (
    id text primary key,
    name text not null,
    reps_mode public.metric_mode not null,
    duration_mode public.metric_mode not null,
    distance_mode public.metric_mode not null,
    load_mode public.metric_mode not null
);

comment on table public.ref_log_formats is
    'What a set of an exercise records. A new format over existing metrics is a new row, no code change.';

-- Reference data, not seed data.
insert into public.ref_log_formats
    (id, name, reps_mode, duration_mode, distance_mode, load_mode)
values
    ('weight_reps', 'Weight and reps', 'required', 'none', 'none', 'required'),
    ('bodyweight_reps', 'Bodyweight reps', 'required', 'none', 'none', 'optional'),
    ('carry', 'Carry', 'none', 'optional', 'optional', 'required'),
    ('hold', 'Hold', 'none', 'required', 'none', 'optional'),
    ('cardio', 'Cardio', 'none', 'optional', 'optional', 'none');


-- =============================================================================
-- Exercise library. Edited in place, not versioned.
-- =============================================================================

-- owner_id defaults to the signed-in user. Scripts run as the database owner, where
-- there is no signed-in user, so they set it themselves (see owner_id_for).
create table public.exercises (
    id bigint generated always as identity primary key,
    owner_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    slug text not null check (slug ~ '^[a-z0-9_]+$'),
    name text not null check (name <> ''),
    log_format text not null references public.ref_log_formats (id) on update cascade,
    laterality text not null references public.ref_laterality_types (id) on update cascade,
    description text,
    cues text[] not null default '{}',
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint exercises_owner_slug_key unique (owner_id, slug),
    constraint exercises_id_owner_key unique (id, owner_id)
);

create function public.set_updated_at() returns trigger
language plpgsql
set search_path = ''
as $$
begin
    new.updated_at := now();
    return new;
end;
$$;

create trigger exercises_set_updated_at
before update on public.exercises
for each row execute function public.set_updated_at();

create table public.exercise_relations (
    owner_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    from_exercise_id bigint not null,
    to_exercise_id bigint not null,
    relation_type text not null references public.ref_relation_types (id) on update cascade,
    created_at timestamptz not null default now(),
    primary key (from_exercise_id, to_exercise_id, relation_type),
    constraint exercise_relations_not_self check (from_exercise_id <> to_exercise_id),
    foreign key (from_exercise_id, owner_id) references public.exercises (id, owner_id),
    foreign key (to_exercise_id, owner_id) references public.exercises (id, owner_id)
);

create index exercise_relations_to_idx on public.exercise_relations (to_exercise_id);
create index exercise_relations_owner_idx on public.exercise_relations (owner_id);


-- =============================================================================
-- Plans: append-only full snapshots. The latest version is the current plan.
-- =============================================================================

create table public.plans (
    id bigint generated always as identity primary key,
    owner_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    slug text not null check (slug ~ '^[a-z0-9_-]+$'),
    name text not null check (name <> ''),
    created_at timestamptz not null default now(),
    constraint plans_owner_slug_key unique (owner_id, slug),
    constraint plans_id_owner_key unique (id, owner_id)
);

create table public.plan_versions (
    id bigint generated always as identity primary key,
    owner_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    plan_id bigint not null,
    version integer not null check (version >= 1),
    body jsonb not null,
    change_note text,
    created_at timestamptz not null default now(),
    unique (plan_id, version),
    constraint plan_versions_id_owner_key unique (id, owner_id),
    foreign key (plan_id, owner_id) references public.plans (id, owner_id)
);

create index plan_versions_owner_idx on public.plan_versions (owner_id);

comment on column public.plan_versions.body is
    'Session templates of the current phase. Shape: docs/schemas/plan-body.schema.json.';

-- The one exception: deleting a user account deletes that user's versions too.
create function public.reject_plan_version_change() returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if tg_op = 'DELETE' and not exists (select 1 from auth.users as u where u.id = old.owner_id) then
        return old;
    end if;
    raise exception 'plan versions are immutable (% refused), commit a new version instead', tg_op;
end;
$$;

create trigger plan_versions_immutable
before update or delete on public.plan_versions
for each row execute function public.reject_plan_version_change();

create trigger plan_versions_no_truncate
before truncate on public.plan_versions
for each statement execute function public.reject_plan_version_change();

-- commit_plan_version sets this flag for its own insert only.
create function public.require_commit_plan_version() returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if coalesce(current_setting('tracker.committing_plan_version', true), '') <> 'on' then
        raise exception 'write plan versions with commit_plan_version()';
    end if;
    return new;
end;
$$;

create trigger plan_versions_insert_through_commit
before insert on public.plan_versions
for each row execute function public.require_commit_plan_version();

-- Checks the body, assigns the next version number and inserts it.
-- The only way to write a plan version. The plan itself must exist in plans.
-- plan_owner is the signed-in user; scripts run as the database owner pass it.
-- It runs with the caller's rights, so a user can only ever reach their own plans.
create function public.commit_plan_version(
    plan_slug text,
    body jsonb,
    change_note text default null,
    plan_owner uuid default auth.uid()
) returns public.plan_versions
language plpgsql
set search_path = ''
as $$
declare
    target public.plans;
    session record;
    bad_keys text[];
    missing bigint[];
    next_version integer;
    result public.plan_versions;
begin
    if plan_owner is null then
        raise exception 'no plan owner: sign in, or pass plan_owner'
            using errcode = 'invalid_parameter_value';
    end if;

    -- Locking the plan serializes commits, so version numbers cannot collide.
    select * into target from public.plans as p
    where p.slug = plan_slug and p.owner_id = plan_owner
    for update;
    if not found then
        raise exception 'unknown plan %', plan_slug using errcode = 'no_data_found';
    end if;

    -- The shape of docs/schemas/plan-body.schema.json.
    if jsonb_typeof(body) is distinct from 'object'
        or jsonb_typeof(body -> 'sessions') is distinct from 'object' then
        raise exception 'body must be an object with a "sessions" object'
            using errcode = 'invalid_parameter_value';
    end if;
    select array_agg(k) into bad_keys
    from jsonb_object_keys(body) as k
    where k not in ('sessions', 'phase', 'notes');
    if bad_keys is not null then
        raise exception 'unknown keys in body: %', bad_keys using errcode = 'invalid_parameter_value';
    end if;

    for session in select s.key, s.value from jsonb_each(body -> 'sessions') as s loop
        if session.key !~ '^[a-z0-9_]+$' then
            raise exception 'session key % must be a lowercase slug', session.key
                using errcode = 'invalid_parameter_value';
        end if;
        if jsonb_typeof(session.value) is distinct from 'object'
            or jsonb_typeof(session.value -> 'exercise_ids') is distinct from 'array' then
            raise exception 'session % needs an "exercise_ids" array', session.key
                using errcode = 'invalid_parameter_value';
        end if;
        select array_agg(k) into bad_keys
        from jsonb_object_keys(session.value) as k
        where k not in ('exercise_ids', 'notes');
        if bad_keys is not null then
            raise exception 'unknown keys in session %: %', session.key, bad_keys
                using errcode = 'invalid_parameter_value';
        end if;
        if exists (
            select 1 from jsonb_array_elements(session.value -> 'exercise_ids') as e
            where jsonb_typeof(e) <> 'number' or e::numeric <> trunc(e::numeric)
        ) then
            raise exception 'session %: exercise ids must be whole numbers', session.key
                using errcode = 'invalid_parameter_value';
        end if;
        if (select count(*) <> count(distinct e) from jsonb_array_elements(session.value -> 'exercise_ids') as e) then
            raise exception 'session %: an exercise is listed twice', session.key
                using errcode = 'invalid_parameter_value';
        end if;
    end loop;

    select array_agg(distinct ids.id order by ids.id) into missing
    from (
        select e::bigint as id
        from jsonb_each(body -> 'sessions') as s,
            jsonb_array_elements(s.value -> 'exercise_ids') as e
    ) as ids
    where not exists (
        select 1 from public.exercises as x where x.id = ids.id and x.owner_id = target.owner_id
    );
    if missing is not null then
        raise exception 'unknown exercise ids: %', missing using errcode = 'foreign_key_violation';
    end if;

    select coalesce(max(v.version), 0) + 1 into next_version
    from public.plan_versions as v where v.plan_id = target.id;

    perform set_config('tracker.committing_plan_version', 'on', true);
    insert into public.plan_versions (owner_id, plan_id, version, body, change_note)
    values (target.owner_id, target.id, next_version, body, change_note)
    returning * into result;
    perform set_config('tracker.committing_plan_version', 'off', true);

    return result;
end;
$$;

create view public.current_plans with (security_invoker = true) as
select distinct on (p.id)
    p.owner_id,
    p.id as plan_id,
    p.slug,
    p.name,
    v.id as plan_version_id,
    v.version,
    v.body,
    v.change_note,
    v.created_at as committed_at
from public.plans as p
inner join public.plan_versions as v on v.plan_id = p.id
order by p.id, v.version desc;

-- The current plan, one row per exercise of each session, with the exercise's details.
create view public.current_plan_exercises with (security_invoker = true) as
select
    c.owner_id,
    c.slug as plan_slug,
    c.version as plan_version,
    s.key as session_key,
    x.position::integer as position,
    e.id as exercise_id,
    e.slug as exercise_slug,
    e.name as exercise_name,
    e.log_format,
    e.laterality
from public.current_plans as c
cross join lateral jsonb_each(c.body -> 'sessions') as s
cross join lateral jsonb_array_elements_text(s.value -> 'exercise_ids') with ordinality as x (exercise_id, position)
inner join public.exercises as e on e.id = x.exercise_id::bigint;


-- =============================================================================
-- Workouts, each stamped with the plan version it was planned from.
-- =============================================================================

create table public.workouts (
    id bigint generated always as identity primary key,
    owner_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    plan_version_id bigint,
    session_key text,
    scheduled_for date,
    performed_at timestamptz,
    source text not null default 'manual' references public.ref_workout_sources (id) on update cascade,
    external_id text,
    notes text,
    created_at timestamptz not null default now(),
    constraint workouts_owner_external_id_key unique (owner_id, external_id),
    constraint workouts_id_owner_key unique (id, owner_id),
    foreign key (plan_version_id, owner_id) references public.plan_versions (id, owner_id)
);

create index workouts_owner_performed_idx on public.workouts (owner_id, performed_at);

comment on column public.workouts.plan_version_id is 'Set at creation, never updated.';

create function public.keep_workout_plan_version() returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if new.plan_version_id is distinct from old.plan_version_id then
        raise exception 'the plan version of a workout cannot change';
    end if;
    return new;
end;
$$;

create trigger workouts_keep_plan_version
before update on public.workouts
for each row execute function public.keep_workout_plan_version();

-- =============================================================================
-- Post-workout log: one row per set performed.
-- =============================================================================

-- Load convention: load_lb is the total external load in lb, negative for
-- assistance; both null means no external load. load_lb needs a load_type, and a
-- load_type needs load_lb unless ref_load_types.load_lb_optional (checked by the
-- trigger below).
create table public.sets (
    id bigint generated always as identity primary key,
    owner_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    workout_id bigint not null,
    exercise_id bigint not null,
    set_number integer not null check (set_number >= 1),
    reps integer check (reps >= 0),
    duration_s numeric check (duration_s > 0),
    distance_m numeric check (distance_m > 0),
    load_lb numeric(6, 2) constraint sets_load_lb_not_zero check (load_lb <> 0),
    load_type text references public.ref_load_types (id) on update cascade,
    notes text,
    created_at timestamptz not null default now(),
    unique (workout_id, exercise_id, set_number),
    constraint sets_has_measure check (
        reps is not null or duration_s is not null or distance_m is not null
    ),
    constraint sets_load_lb_needs_type check (load_lb is null or load_type is not null),
    foreign key (workout_id, owner_id) references public.workouts (id, owner_id),
    foreign key (exercise_id, owner_id) references public.exercises (id, owner_id)
);

create index sets_exercise_id_idx on public.sets (exercise_id);
create index sets_owner_idx on public.sets (owner_id);

comment on column public.sets.set_number is
    'Counts every set of the exercise in the workout. A per_side exercise has one row per side.';
comment on column public.sets.reps is
    'For an alternate_side exercise, the total of both sides.';

-- required: must be present. none: must be absent. optional: either.
create function public.check_metric(
    metric text,
    mode public.metric_mode,
    present boolean,
    format text
) returns void
language plpgsql
immutable
set search_path = ''
as $$
begin
    if mode = 'required' and not present then
        raise exception '% is required for exercises logged as %', metric, format
            using errcode = 'check_violation';
    elsif mode = 'none' and present then
        raise exception '% is not recorded for exercises logged as %', metric, format
            using errcode = 'check_violation';
    end if;
end;
$$;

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

-- Every set, with its workout, plan version and exercise: the log, ready to query.
create view public.set_log with (security_invoker = true) as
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
    s.notes
from public.sets as s
inner join public.workouts as w on w.id = s.workout_id
inner join public.exercises as e on e.id = s.exercise_id
left join public.plan_versions as v on v.id = w.plan_version_id
left join public.plans as p on p.id = v.plan_id;


-- =============================================================================
-- Users
-- =============================================================================

-- For scripts run as the database owner: the user to write rows for.
create function public.owner_id_for(user_email text) returns uuid
language plpgsql
stable
set search_path = ''
as $$
declare
    result uuid;
begin
    select u.id into result from auth.users as u where lower(u.email) = lower(user_email);
    if not found then
        raise exception 'no user with email %', user_email using errcode = 'no_data_found';
    end if;
    return result;
end;
$$;


-- =============================================================================
-- Access
-- =============================================================================

-- Row level security on every table. The database owner (dashboard, CLI, service
-- role) bypasses it; signed-in users get the policies below; anon gets nothing.
alter table public.ref_load_types enable row level security;
alter table public.ref_laterality_types enable row level security;
alter table public.ref_relation_types enable row level security;
alter table public.ref_workout_sources enable row level security;
alter table public.ref_log_formats enable row level security;
alter table public.exercises enable row level security;
alter table public.exercise_relations enable row level security;
alter table public.plans enable row level security;
alter table public.plan_versions enable row level security;
alter table public.workouts enable row level security;
alter table public.sets enable row level security;

-- Signed-in users read the shared lookup lists. Only the database owner changes them.
create policy "signed-in users read" on public.ref_load_types for select to authenticated using (true);
create policy "signed-in users read" on public.ref_laterality_types for select to authenticated using (true);
create policy "signed-in users read" on public.ref_relation_types for select to authenticated using (true);
create policy "signed-in users read" on public.ref_workout_sources for select to authenticated using (true);
create policy "signed-in users read" on public.ref_log_formats for select to authenticated using (true);

-- Signed-in users read and write their own rows, and only those.
create policy "owners only" on public.exercises for all to authenticated
    using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy "owners only" on public.exercise_relations for all to authenticated
    using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy "owners only" on public.plans for all to authenticated
    using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy "owners only" on public.plan_versions for all to authenticated
    using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy "owners only" on public.workouts for all to authenticated
    using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy "owners only" on public.sets for all to authenticated
    using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));

-- Least privilege, on top of RLS. anon (no sign-in) gets nothing at all. Signed-in
-- users cannot write the lookup lists, and cannot truncate, which RLS does not cover.
revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;
alter default privileges in schema public revoke all on tables from anon;
alter default privileges in schema public revoke all on sequences from anon;
revoke insert, update, delete on
    public.ref_load_types, public.ref_laterality_types, public.ref_relation_types,
    public.ref_workout_sources, public.ref_log_formats
from authenticated;
revoke truncate, references, trigger on all tables in schema public from authenticated;

revoke execute on all functions in schema public from public, anon, authenticated;
alter default privileges in schema public revoke execute on functions from public, anon;
grant execute on function public.commit_plan_version(text, jsonb, text, uuid) to authenticated;
grant execute on function public.check_metric(text, public.metric_mode, boolean, text) to authenticated;
