-- Step 3 of 11: new tables.
--
-- Profile:    profiles (time zone)
-- Library:    exercise_notes
-- Routine:    routine_sessions, routine_exercises, slot_assignments
-- Program:    programs, cycles, prescriptions (placeholder: nothing writes them in v2)
-- Actual:     rep_max_records
--
-- Every user-owned row carries user_id: default auth.uid(), cascading from
-- auth.users, with a composite (parent_id, user_id) foreign key to its parent, so a
-- row can never hang under another user's row. Indexes are in step 7, policies in
-- step 8, triggers in step 9.
--
-- Links to exercises and session types are plain foreign keys (a row may point at a
-- starter), DEFERRABLE INITIALLY DEFERRED: deleting an account cascades to its
-- exercises and its routine rows in no fixed order, and checked per statement the
-- exercise key can fire before the slot pointing at it is gone.

-- Needed for the no-overlap exclusion constraint on cycles.
create extension if not exists btree_gist with schema extensions;

-- ---------------------------------------------------------------- Profile

-- One row per user, optional. No trigger on auth.users: a missing row means the
-- defaults (user_time_zone below).
create table public.profiles (
    id uuid primary key default auth.uid() references auth.users (id) on delete cascade,
    time_zone text not null default 'America/New_York',
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create function public.is_time_zone(zone text) returns boolean
language sql stable set search_path = '' as $$
    select exists (select 1 from pg_catalog.pg_timezone_names as z where z.name = zone);
$$;

alter table public.profiles
    add constraint profiles_time_zone_check check (public.is_time_zone(time_zone));

comment on table public.profiles is 'App settings per user. id = auth.users.id.';
comment on column public.profiles.time_zone is
    'IANA zone, such as America/New_York. Turns performed_at into session_date, and decides "today".';

-- The user's zone, America/New_York without a profile row. Used by the backfill
-- (step 5), log_workout and the views (step 9).
create function public.user_time_zone(for_user uuid default auth.uid()) returns text
language sql stable set search_path = '' as $$
    select coalesce(
        (select p.time_zone from public.profiles as p where p.id = for_user),
        'America/New_York'
    );
$$;

create function public.user_today(for_user uuid default auth.uid()) returns date
language sql stable set search_path = '' as $$
    select (now() at time zone public.user_time_zone(for_user))::date;
$$;

-- ---------------------------------------------------------------- Library

-- A user's own notes and extra cues on any exercise they can use, starter or own.
-- They add to the exercise's standard description and cues; only the user sees them.
create table public.exercise_notes (
    id bigint generated always as identity primary key,
    user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    exercise_id bigint not null references public.exercises (id) on delete cascade
        deferrable initially deferred,
    notes text,
    cues text[] not null default '{}',
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint exercise_notes_user_exercise_key unique (user_id, exercise_id)
);

-- ---------------------------------------------------------------- Routine

-- One session of a routine version, such as "Leg day A". Frozen with its version.
create table public.routine_sessions (
    id bigint generated always as identity primary key,
    user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    routine_version_id bigint not null,
    session_type_id bigint not null references public.ref_session_types (id) deferrable initially deferred,
    name text not null check (name <> ''),
    notes text,
    created_at timestamptz not null default now(),
    constraint routine_sessions_version_name_key unique (routine_version_id, name),
    constraint routine_sessions_id_user_key unique (id, user_id),
    constraint routine_sessions_routine_version_id_user_id_fkey foreign key (routine_version_id, user_id)
        references public.routine_versions (id, user_id) on delete cascade
);

-- A slot: the default exercise for one place in a session. No load, no targets.
create table public.routine_exercises (
    id bigint generated always as identity primary key,
    user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    routine_session_id bigint not null,
    exercise_id bigint not null references public.exercises (id) deferrable initially deferred,
    suggested_order smallint check (suggested_order >= 1),
    created_at timestamptz not null default now(),
    constraint routine_exercises_session_exercise_key unique (routine_session_id, exercise_id),
    constraint routine_exercises_id_user_key unique (id, user_id),
    constraint routine_exercises_routine_session_id_user_id_fkey foreign key (routine_session_id, user_id)
        references public.routine_sessions (id, user_id) on delete cascade
);

-- Append-only: within a version, a slot's exercise changes only by a new
-- assignment. The slot's current exercise is its latest assignment, else its default.
create table public.slot_assignments (
    id bigint generated always as identity primary key,
    user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    routine_exercise_id bigint not null,
    exercise_id bigint not null references public.exercises (id) deferrable initially deferred,
    effective_from date not null,
    reason text not null check (reason in ('progression', 'modification', 'alternative')),
    created_at timestamptz not null default now(),
    constraint slot_assignments_slot_date_key unique (routine_exercise_id, effective_from),
    constraint slot_assignments_routine_exercise_id_user_id_fkey foreign key (routine_exercise_id, user_id)
        references public.routine_exercises (id, user_id) on delete cascade
);

-- ---------------------------------------------------------------- Program

create table public.programs (
    id bigint generated always as identity primary key,
    user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    name text not null check (name <> ''),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint programs_id_user_key unique (id, user_id)
);

-- Macro, meso and micro cycles in one table. Every level is optional; a micro's
-- parent is a meso and a meso's a macro (not enforced: parked). Cycles of the same
-- level never overlap within a program; different programs may.
create table public.cycles (
    id bigint generated always as identity primary key,
    user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    program_id bigint not null,
    parent_id bigint,
    name text check (name <> ''),
    level text not null check (level in ('macro', 'meso', 'micro')),
    start_date date not null,
    end_date date not null,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint cycles_dates_check check (end_date >= start_date),
    constraint cycles_not_own_parent check (parent_id <> id),
    constraint cycles_id_user_key unique (id, user_id),
    constraint cycles_program_id_user_id_fkey foreign key (program_id, user_id)
        references public.programs (id, user_id) on delete cascade,
    constraint cycles_parent_id_user_id_fkey foreign key (parent_id, user_id)
        references public.cycles (id, user_id) on delete cascade,
    constraint cycles_no_overlap exclude using gist (
        program_id with =,
        level with =,
        daterange(start_date, end_date, '[]') with &&
    )
);

-- Doses one slot for one microcycle.
create table public.prescriptions (
    id bigint generated always as identity primary key,
    user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    routine_exercise_id bigint not null,
    microcycle_id bigint not null,
    target_sets smallint not null check (target_sets >= 1),
    target_reps smallint check (target_reps >= 1),  -- null for holds, carries, runs
    intensity_type text check (intensity_type in ('rpe', 'rir', 'pct_1rm')),
    intensity_value numeric(4, 1),
    target_load_lb numeric(6, 2) check (target_load_lb <> 0),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint prescriptions_slot_micro_key unique (routine_exercise_id, microcycle_id),
    constraint prescriptions_intensity_pair check ((intensity_type is null) = (intensity_value is null)),
    constraint prescriptions_intensity_range check (
        intensity_type is null
        or (intensity_type = 'rpe' and intensity_value between 1 and 10)
        or (intensity_type = 'rir' and intensity_value between 0 and 10)
        or (intensity_type = 'pct_1rm' and intensity_value > 0 and intensity_value <= 100)
    ),
    constraint prescriptions_routine_exercise_id_user_id_fkey foreign key (routine_exercise_id, user_id)
        references public.routine_exercises (id, user_id) on delete cascade deferrable initially deferred,
    constraint prescriptions_microcycle_id_user_id_fkey foreign key (microcycle_id, user_id)
        references public.cycles (id, user_id) on delete cascade
);

-- ---------------------------------------------------------------- Actual

-- rep_max_records points at a set by (id, user_id), like every other cross-table link.
alter table public.sets add constraint sets_id_user_key unique (id, user_id);

-- Append-only. A set may source at most one record.
create table public.rep_max_records (
    id bigint generated always as identity primary key,
    user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    exercise_id bigint not null references public.exercises (id) deferrable initially deferred,
    source_set_id bigint,
    load_lb numeric(6, 2) not null check (load_lb <> 0),
    reps smallint not null check (reps >= 1),
    recorded_on date not null,
    source text not null check (source in ('tested', 'manual')),
    created_at timestamptz not null default now(),
    constraint rep_max_records_source_set_key unique (source_set_id),
    -- log_workout(overwrite) deletes and re-inserts a session's sets: the record
    -- stays, unlinked. Step 9's append-only trigger allows exactly this update.
    constraint rep_max_records_source_set_id_user_id_fkey foreign key (source_set_id, user_id)
        references public.sets (id, user_id) on delete set null (source_set_id)
);

-- Same least-privilege grants as the init migration gave the older tables.
revoke truncate, references, trigger on
    public.profiles, public.exercise_notes,
    public.routine_sessions, public.routine_exercises, public.slot_assignments,
    public.programs, public.cycles, public.prescriptions, public.rep_max_records
from authenticated;

revoke execute on function
    public.is_time_zone(text), public.user_time_zone(uuid), public.user_today(uuid)
from public, anon;
grant execute on function
    public.is_time_zone(text), public.user_time_zone(uuid), public.user_today(uuid)
to authenticated;

create trigger profiles_set_updated_at before update on public.profiles
for each row execute function public.set_updated_at();
create trigger exercise_notes_set_updated_at before update on public.exercise_notes
for each row execute function public.set_updated_at();
create trigger programs_set_updated_at before update on public.programs
for each row execute function public.set_updated_at();
create trigger cycles_set_updated_at before update on public.cycles
for each row execute function public.set_updated_at();
create trigger prescriptions_set_updated_at before update on public.prescriptions
for each row execute function public.set_updated_at();
