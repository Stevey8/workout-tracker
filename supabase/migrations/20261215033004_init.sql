-- Workout tracker v1.
-- Exercise library (+ tracking profiles, relations) -> plan -> workouts -> post-workout log.
-- Only the ref_ tables get rows here, as reference data. Every other table starts empty.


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
-- Tracking profiles: how an exercise is measured. Values live on sets.
-- =============================================================================

create table public.ref_tracking_profiles (
    id bigint generated always as identity primary key,
    slug text not null unique,
    name text not null,
    reps_mode public.metric_mode not null,
    duration_mode public.metric_mode not null,
    distance_mode public.metric_mode not null,
    load_mode public.metric_mode not null
);

comment on table public.ref_tracking_profiles is
    'How an exercise is measured. A new profile over existing metrics is a new row, no code change.';

-- Reference data, not seed data.
insert into public.ref_tracking_profiles
    (slug, name, reps_mode, duration_mode, distance_mode, load_mode)
values
    ('weight_reps', 'Weight and reps', 'required', 'none', 'none', 'required'),
    ('bodyweight_reps', 'Bodyweight reps', 'required', 'none', 'none', 'optional'),
    ('carry', 'Carry', 'none', 'optional', 'optional', 'required'),
    ('hold', 'Hold', 'none', 'required', 'none', 'optional'),
    ('cardio', 'Cardio', 'none', 'optional', 'optional', 'none');


-- =============================================================================
-- Exercise library. Edited in place, not versioned.
-- =============================================================================

create table public.exercises (
    id bigint generated always as identity primary key,
    slug text not null unique check (slug ~ '^[a-z0-9_]+$'),
    name text not null check (name <> ''),
    description text,
    cues text[] not null default '{}',
    tracking_profile_id bigint not null
        references public.ref_tracking_profiles (id) on delete restrict,
    laterality text not null references public.ref_laterality_types (id) on update cascade,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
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
    from_exercise_id bigint not null references public.exercises (id) on delete restrict,
    to_exercise_id bigint not null references public.exercises (id) on delete restrict,
    relation_type text not null references public.ref_relation_types (id) on update cascade,
    created_at timestamptz not null default now(),
    primary key (from_exercise_id, to_exercise_id, relation_type),
    constraint exercise_relations_not_self check (from_exercise_id <> to_exercise_id)
);

create index exercise_relations_to_idx on public.exercise_relations (to_exercise_id);


-- =============================================================================
-- Plans: append-only full snapshots. The latest version is the current plan.
-- =============================================================================

create table public.plans (
    id bigint generated always as identity primary key,
    slug text not null unique check (slug ~ '^[a-z0-9_-]+$'),
    name text not null check (name <> ''),
    created_at timestamptz not null default now()
);

create table public.plan_versions (
    id bigint generated always as identity primary key,
    plan_id bigint not null references public.plans (id) on delete restrict,
    version integer not null check (version >= 1),
    body jsonb not null,
    change_note text,
    created_at timestamptz not null default now(),
    unique (plan_id, version)
);

comment on column public.plan_versions.body is
    'Session templates of the current phase. Shape: docs/schemas/plan-body.schema.json.';

create function public.reject_plan_version_change() returns trigger
language plpgsql
set search_path = ''
as $$
begin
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
create function public.commit_plan_version(
    plan_slug text,
    body jsonb,
    change_note text default null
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
    -- Locking the plan serializes commits, so version numbers cannot collide.
    select * into target from public.plans as p where p.slug = plan_slug for update;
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
    where not exists (select 1 from public.exercises as x where x.id = ids.id);
    if missing is not null then
        raise exception 'unknown exercise ids: %', missing using errcode = 'foreign_key_violation';
    end if;

    select coalesce(max(v.version), 0) + 1 into next_version
    from public.plan_versions as v where v.plan_id = target.id;

    perform set_config('tracker.committing_plan_version', 'on', true);
    insert into public.plan_versions (plan_id, version, body, change_note)
    values (target.id, next_version, body, change_note)
    returning * into result;
    perform set_config('tracker.committing_plan_version', 'off', true);

    return result;
end;
$$;

create view public.current_plans with (security_invoker = true) as
select distinct on (p.id)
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


-- =============================================================================
-- Workouts, each stamped with the plan version it was planned from.
-- =============================================================================

create table public.workouts (
    id bigint generated always as identity primary key,
    plan_version_id bigint references public.plan_versions (id) on delete restrict,
    session_key text,
    scheduled_for date,
    performed_at timestamptz,
    source text not null default 'manual' references public.ref_workout_sources (id) on update cascade,
    external_id text unique,
    notes text,
    created_at timestamptz not null default now()
);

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
    workout_id bigint not null references public.workouts (id) on delete restrict,
    exercise_id bigint not null references public.exercises (id) on delete restrict,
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
    constraint sets_load_lb_needs_type check (load_lb is null or load_type is not null)
);

create index sets_exercise_id_idx on public.sets (exercise_id);

comment on column public.sets.set_number is
    'Counts every set of the exercise in the workout. A per_side exercise has one row per side.';
comment on column public.sets.reps is
    'For an alternate_side exercise, the total of both sides.';

-- required: must be present. none: must be absent. optional: either.
create function public.check_metric(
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
        raise exception '% is required for exercises tracked as %', metric, profile
            using errcode = 'check_violation';
    elsif mode = 'none' and present then
        raise exception '% is not tracked for exercises tracked as %', metric, profile
            using errcode = 'check_violation';
    end if;
end;
$$;

-- Checks a set against its load type and its exercise's tracking profile. Generic:
-- no rule names an exercise, a profile or a load type. Load counts as present when
-- load_type is set, so a band without a known resistance is loaded.
create function public.check_set_against_profile() returns trigger
language plpgsql
set search_path = ''
as $$
declare
    profile public.ref_tracking_profiles;
begin
    if new.load_type is not null and new.load_lb is null and not exists (
        select 1 from public.ref_load_types as t
        where t.id = new.load_type and t.load_lb_optional
    ) then
        raise exception 'load_lb is required for load type %', new.load_type
            using errcode = 'check_violation';
    end if;

    select p.* into profile
    from public.exercises as e
    inner join public.ref_tracking_profiles as p on p.id = e.tracking_profile_id
    where e.id = new.exercise_id;
    if not found then
        return new;  -- the foreign key reports the unknown exercise
    end if;

    perform public.check_metric('reps', profile.reps_mode, new.reps is not null, profile.slug);
    perform public.check_metric('duration_s', profile.duration_mode, new.duration_s is not null, profile.slug);
    perform public.check_metric('distance_m', profile.distance_mode, new.distance_m is not null, profile.slug);
    perform public.check_metric('load', profile.load_mode, new.load_type is not null, profile.slug);
    return new;
end;
$$;

create trigger sets_check_profile
before insert or update on public.sets
for each row execute function public.check_set_against_profile();


-- =============================================================================
-- Access
-- =============================================================================

-- Row level security without policies: only the owner reads and writes. This keeps
-- the tables out of Supabase's public API until policies are added.
alter table public.ref_load_types enable row level security;
alter table public.ref_laterality_types enable row level security;
alter table public.ref_relation_types enable row level security;
alter table public.ref_workout_sources enable row level security;
alter table public.ref_tracking_profiles enable row level security;
alter table public.exercises enable row level security;
alter table public.exercise_relations enable row level security;
alter table public.plans enable row level security;
alter table public.plan_versions enable row level security;
alter table public.workouts enable row level security;
alter table public.sets enable row level security;

revoke execute on function public.commit_plan_version(text, jsonb, text) from public, anon, authenticated;
revoke execute on function public.check_metric(text, public.metric_mode, boolean, text) from public, anon, authenticated;
