-- Step 2 of 11: reference and starter data.
--
-- Starters are rows with user_id null, shared by every user and read-only to them:
-- 15 session types and 9 exercises here, their relationships in step 4. Adding
-- starters later needs no schema change, only a migration that inserts rows (see
-- tracker.maintenance below, and merge_into_starter in step 5 for a user who
-- already has the slug).
--
-- ref_workout_sources changes shape from a text id to bigint id + unique slug.
-- Its rows stay; their old text id becomes the slug.

-- ---------------------------------------------------------------- session types

create table public.ref_session_types (
    id bigint generated always as identity primary key,
    -- Defaults to the signed-in user. Scripts run as the database owner have no
    -- signed-in user and must name one: a null user_id is a starter, and step 9's
    -- guard refuses that outside a maintenance migration.
    user_id uuid default auth.uid() references auth.users (id) on delete cascade,
    name text not null check (name <> ''),
    slug text not null check (slug ~ '^[a-z0-9_]+$'),
    category text not null check (category in ('strength', 'power', 'cardio', 'mobility')),
    sort_order smallint not null default 0,
    is_archived boolean not null default false,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    -- One slug per user, and one among the starters (null counts as one owner).
    constraint ref_session_types_user_slug_key unique nulls not distinct (user_id, slug),
    constraint ref_session_types_id_user_key unique (id, user_id)
);

comment on table public.ref_session_types is
    'One type per session: a combined day such as Leg + Core is its own type. user_id null = starter.';

create trigger ref_session_types_set_updated_at
before update on public.ref_session_types
for each row execute function public.set_updated_at();

insert into public.ref_session_types (user_id, slug, name, category, sort_order) values
    (null, 'lower', 'Lower (leg)', 'strength', 1),
    (null, 'upper', 'Upper', 'strength', 2),
    (null, 'chest', 'Chest', 'strength', 3),
    (null, 'back', 'Back', 'strength', 4),
    (null, 'shoulder', 'Shoulder', 'strength', 5),
    (null, 'arm', 'Arm', 'strength', 6),
    (null, 'core', 'Core', 'strength', 7),
    (null, 'full_body', 'Full body', 'strength', 8),
    (null, 'plyo', 'Plyo', 'power', 9),
    (null, 'sprint', 'Sprint', 'power', 10),
    (null, 'run', 'Run', 'cardio', 11),
    (null, 'bike', 'Bike', 'cardio', 12),
    (null, 'swim', 'Swim', 'cardio', 13),
    (null, 'stretch', 'Stretch (static)', 'mobility', 14),
    (null, 'mobility_stretch', 'Mobility/stretch (dynamic)', 'mobility', 15),
    (null, 'yoga', 'Yoga', 'mobility', 16);

-- ---------------------------------------------------------------- exercises

-- Starters have no owner. Their links to sets, slots and relationships become
-- plain foreign keys: a user's set may point at a starter, which the composite
-- (exercise_id, user_id) key cannot express. RLS (step 8) checks that every
-- exercise a row points at is a starter or the user's own.
alter table public.exercises alter column user_id drop not null;
alter table public.exercise_relationships alter column user_id drop not null;

alter table public.exercises drop constraint exercises_user_slug_key;
alter table public.exercises
    add constraint exercises_user_slug_key unique nulls not distinct (user_id, slug);

alter table public.sets drop constraint sets_exercise_id_user_id_fkey;
alter table public.exercise_relationships
    drop constraint exercise_relationships_from_exercise_id_user_id_fkey,
    drop constraint exercise_relationships_to_exercise_id_user_id_fkey;
-- Validated in step 6. NOT VALID still checks every new row.
alter table public.sets
    add constraint sets_exercise_id_fkey foreign key (exercise_id)
        references public.exercises (id) not valid;
alter table public.exercise_relationships
    add constraint exercise_relationships_from_exercise_id_fkey foreign key (from_exercise_id)
        references public.exercises (id) not valid,
    add constraint exercise_relationships_to_exercise_id_fkey foreign key (to_exercise_id)
        references public.exercises (id) not valid;

comment on column public.exercises.user_id is 'Owner. Null = starter: shared by every user, read-only to them.';
comment on column public.exercises.description is 'Standard description. A user adds their own in exercise_notes.';

-- A slug names one specific movement. The equipment is recorded on the set
-- (load_type), so one row covers barbell, dumbbell and cable variants.
insert into public.exercises (user_id, slug, name, log_format, laterality, description, cues) values
    (null, 'bodyweight_squat', 'Bodyweight Squat', 'bodyweight_reps', 'bilateral',
        'Squat with no added load. The base of the squat progression.',
        array['Feet about shoulder width', 'Sit between the hips', 'Knees track over the toes']),
    (null, 'goblet_squat', 'Goblet Squat', 'weight_reps', 'bilateral',
        'Squat holding one dumbbell or kettlebell at the chest.',
        array['Weight close to the chest', 'Elbows inside the knees at the bottom', 'Chest up']),
    (null, 'back_squat', 'Back Squat', 'weight_reps', 'bilateral',
        'Barbell on the upper back. The most common barbell squat.',
        array['Brace before each rep', 'Knees track over the toes', 'Drive up through the whole foot']),
    (null, 'front_squat', 'Front Squat', 'weight_reps', 'bilateral',
        'Barbell racked on the front of the shoulders. More upright than the back squat.',
        array['Elbows high', 'Upright torso', 'Knees forward over the toes']),
    (null, 'bench_press', 'Bench Press', 'weight_reps', 'bilateral',
        'Flat barbell bench press.',
        array['Shoulder blades back and down', 'Feet planted', 'Bar to the lower chest']),
    (null, 'deadlift', 'Deadlift', 'weight_reps', 'bilateral',
        'Conventional barbell deadlift from the floor.',
        array['Bar over mid-foot', 'Flat back', 'Push the floor away']),
    (null, 'shoulder_press', 'Shoulder Press', 'weight_reps', 'bilateral',
        'Standing overhead press, barbell or dumbbells.',
        array['Squeeze glutes and brace', 'Head through at the top', 'No lean back']),
    (null, 'reverse_fly', 'Reverse Fly', 'weight_reps', 'bilateral',
        'Bent-over or machine rear-delt fly.',
        array['Slight bend in the elbows', 'Lead with the elbows', 'No swinging']),
    (null, 'bicep_curl', 'Bicep Curl', 'weight_reps', 'bilateral',
        'Standing curl, any equipment.',
        array['Elbows at the sides', 'Full range', 'Control the way down']);

-- ---------------------------------------------------------------- workout sources

-- text id -> bigint id + slug. workout_sessions.source points at the slug until
-- step 10 drops it (the source moves to sets.source_id).
alter table public.workout_sessions drop constraint workout_sessions_source_fkey;
alter table public.ref_workout_sources drop constraint ref_workout_sources_pkey;
alter table public.ref_workout_sources rename column id to slug;
alter table public.ref_workout_sources
    add column id bigint generated always as identity primary key,
    add column name text,
    add constraint ref_workout_sources_slug_key unique (slug),
    add constraint ref_workout_sources_slug_check check (slug ~ '^[a-z0-9_]+$');
update public.ref_workout_sources set name = case slug
    when 'manual' then 'Manual entry'
    when 'apple_health' then 'Apple Health'
    else initcap(replace(slug, '_', ' '))
end;
alter table public.ref_workout_sources alter column name set not null;
alter table public.workout_sessions
    add constraint workout_sessions_source_fkey foreign key (source)
    references public.ref_workout_sources (slug) on update cascade;

-- ref_session_types gets its policies in step 8: users may add their own rows.
alter table public.ref_session_types enable row level security;
revoke truncate, references, trigger on public.ref_session_types from authenticated;
