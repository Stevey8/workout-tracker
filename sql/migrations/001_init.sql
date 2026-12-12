-- Initial tables. The runner wraps this in a transaction.

create table implements (
    id text primary key,
    base_weight_lb numeric check (base_weight_lb >= 0)  -- null: unknown
);

insert into implements (id, base_weight_lb) values
    ('barbell', 45),
    ('ez_bar', null),
    ('trap_bar', null),
    ('dumbbell', null),
    ('kettlebell', null),
    ('cable', null),
    ('machine', null),
    ('plate', null),
    ('med_ball', null),
    ('band', null),
    ('bodyweight', null);

-- Written by `tracker load exercises`. Categories are checked by the validator.
create table exercises (
    id text primary key,
    name text not null,
    category text not null,
    equipment text[] not null,
    load_basis text not null
        check (load_basis in ('per_side', 'per_hand', 'total', 'bodyweight', 'none')),
    default_implement text not null references implements (id),
    unilateral boolean not null,
    refs jsonb,
    cue text,
    active boolean not null default true
);

-- Written by `tracker load plan`.
create table plans (
    id text primary key,
    start_date date not null,
    end_date date not null,
    phase text,
    doc jsonb not null,
    git_sha text,
    loaded_at timestamptz not null default now()
);

create table workouts (
    id bigint generated always as identity primary key,
    date date not null,
    session_id text not null,
    plan_id text references plans (id),
    status text not null check (status in ('done', 'partial', 'skipped')),
    notes text,
    created_at timestamptz not null default now(),
    unique (date, session_id)
);

-- One row per set.
create table sets (
    id bigint generated always as identity primary key,
    workout_id bigint not null references workouts (id),
    exercise_id text not null references exercises (id),
    set_number integer not null check (set_number >= 0),
    side text check (side in ('left', 'right', 'both')),
    reps integer check (reps >= 0),
    seconds numeric check (seconds >= 0),
    distance_m numeric check (distance_m >= 0),
    load numeric check (load >= 0),
    unit text check (unit in ('lb', 'kg', 'bw')),
    load_basis text check (load_basis in ('per_side', 'per_hand', 'total')),
    implement_id text references implements (id),
    rpe numeric check (rpe between 1 and 10),
    notes text,
    source text not null check (source in ('claude', 'backfill', 'manual')),
    created_at timestamptz not null default now(),
    -- side is often null, and two nulls must count as the same set.
    unique nulls not distinct (workout_id, exercise_id, set_number, side)
);

create index sets_exercise_id_idx on sets (exercise_id);

-- Supabase serves the public schema over its API. Row level security without
-- policies blocks that access. The owner of the tables is not affected.
alter table implements enable row level security;
alter table exercises enable row level security;
alter table plans enable row level security;
alter table workouts enable row level security;
alter table sets enable row level security;
