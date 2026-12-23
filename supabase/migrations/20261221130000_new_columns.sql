-- Step 4 of 11: new columns on existing tables.
--
-- Nullable first; step 5 backfills, step 6 adds NOT NULL and the constraints.
-- Exception: columns with a constant default (is_composite, set_type) are NOT NULL
-- at once. Postgres fills a constant default without rewriting the table, so this
-- is the same as nullable + backfill + NOT NULL, in one step.

-- exercises
alter table public.exercises
    add column is_composite boolean not null default false;
comment on column public.exercises.is_composite is
    'Logged as one exercise, never split per move, such as forearm six ways.';

-- exercise_relationships: a surrogate id, position (for component), and a key per
-- owner. The old key (from, to, type) would stop two users from each adding the
-- same link between two starters. Starters count as one owner.
alter table public.exercise_relationships
    drop constraint exercise_relationships_pkey,
    add column id bigint generated always as identity primary key,
    add column position smallint,
    add constraint exercise_relationships_user_from_to_type_key
        unique nulls not distinct (user_id, from_exercise_id, to_exercise_id, relationship_type);

comment on column public.exercise_relationships.relationship_type is
    'progression: to is the harder version of from (read backwards, from is a modification of to). '
    'alternative: about the same level, stored once with the smaller id first. '
    'component: to is a part of the composite from, at position.';

-- Starter relationships: the squat progression and one pair of alternatives.
-- An alternative is stored once, smaller id first (checked in step 6).
insert into public.exercise_relationships (user_id, from_exercise_id, to_exercise_id, relationship_type)
select null,
    case when v.kind = 'alternative' then least(f.id, t.id) else f.id end,
    case when v.kind = 'alternative' then greatest(f.id, t.id) else t.id end,
    v.kind
from (values
    ('bodyweight_squat', 'goblet_squat', 'progression'),
    ('goblet_squat', 'back_squat', 'progression'),
    ('back_squat', 'front_squat', 'alternative')
) as v (from_slug, to_slug, kind)
inner join public.exercises as f on f.slug = v.from_slug and f.user_id is null
inner join public.exercises as t on t.slug = v.to_slug and t.user_id is null;

-- routine_versions: new versions no longer write body (step 9); step 10 drops it.
alter table public.routine_versions alter column body drop not null;

-- workout_sessions. session_type_id becomes not null in step 6, after the
-- backfill: every workout has a session type. routine_session_id stays nullable:
-- a workout outside any routine is normal.
alter table public.workout_sessions
    add column session_type_id bigint,
    add column routine_session_id bigint,
    add column microcycle_id bigint,
    add column session_date date,
    add column updated_at timestamptz not null default now();
comment on column public.workout_sessions.performed_at is
    'When it started, if known. session_date is its date in the user''s time zone.';

-- sets
alter table public.sets
    add column set_type text not null default 'working',
    add column actual_rpe numeric(3, 1),
    add column optional_metrics jsonb,
    add column routine_exercise_id bigint,
    add column source_id bigint,
    add column updated_at timestamptz not null default now();
comment on column public.sets.source_id is 'Device that recorded the set. Null = manual entry.';
comment on column public.sets.optional_metrics is 'Rarely used details, such as tempo and rest_s.';
comment on column public.sets.routine_exercise_id is
    'The slot this set filled, if its workout is linked to a routine session. Can be relinked later.';

-- routines: updated_at, like the other editable tables.
alter table public.routines add column updated_at timestamptz not null default now();

create trigger routines_set_updated_at before update on public.routines
for each row execute function public.set_updated_at();
create trigger workout_sessions_set_updated_at before update on public.workout_sessions
for each row execute function public.set_updated_at();
create trigger sets_set_updated_at before update on public.sets
for each row execute function public.set_updated_at();
