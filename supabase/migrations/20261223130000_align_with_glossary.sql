-- Brings the schema in line with reference/glossary.md.
--
-- 1. Rows that can be edited have updated_at. Two tables were missing it:
--    routine_versions (commit_routine_version edits an unused version in place) and
--    exercise_relationships. Existing rows start from their created_at.
-- 2. Comments use the glossary's wording where it had moved on.

-- ------------------------------------------------ updated_at

alter table public.routine_versions add column updated_at timestamptz;
alter table public.exercise_relationships add column updated_at timestamptz;

-- The backfill passes the frozen-version and starter guards, as their own writers do.
select set_config('tracker.committing_routine_version', 'on', true);
select set_config('tracker.maintenance', 'on', true);
update public.routine_versions set updated_at = created_at;
update public.exercise_relationships set updated_at = created_at;
select set_config('tracker.committing_routine_version', 'off', true);
select set_config('tracker.maintenance', 'off', true);

alter table public.routine_versions
    alter column updated_at set default now(),
    alter column updated_at set not null;
alter table public.exercise_relationships
    alter column updated_at set default now(),
    alter column updated_at set not null;

create trigger routine_versions_set_updated_at before update on public.routine_versions
for each row execute function public.set_updated_at();
create trigger exercise_relationships_set_updated_at before update on public.exercise_relationships
for each row execute function public.set_updated_at();

-- ------------------------------------------------ comments

comment on column public.exercises.is_composite is
    'A bundle of parts usually done together, logged as one exercise, such as forearm six ways. '
    'A rep is one full pass through all its parts. Its parts are in description or as component relationships.';
comment on table public.routine_sessions is
    'One session of a routine version, named however the user likes, such as leg day or post-bullpen arm care. '
    'Each has a session type; a workout that follows the routine points to one.';
comment on column public.workout_sessions.external_id is
    'A key for the workout, unique per user, so logging or importing it again updates it instead of adding a duplicate. '
    'The agent builds it from the date and session, such as 2026-12-14-leg, with -2, -3 for more of the same kind that day; '
    'an import uses the other app''s id.';
