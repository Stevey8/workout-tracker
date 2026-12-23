-- Step 1 of 11: renames only.
-- No data changes; nothing is dropped or recreated.
--
-- Postgres tracks policies, foreign keys, indexes, triggers and views by object id,
-- so they keep working across these renames. Function bodies are plain text and
-- do not: log_workout, commit_plan_version and the trigger functions name the old
-- tables until step 9 (functions_and_views) rewrites them. Apply steps 1 to 9 together.

-- Owner column: owner_id -> user_id on every user-owned table.
alter table public.exercises rename column owner_id to user_id;
alter table public.exercise_relations rename column owner_id to user_id;
alter table public.plans rename column owner_id to user_id;
alter table public.plan_versions rename column owner_id to user_id;
alter table public.workouts rename column owner_id to user_id;
alter table public.sets rename column owner_id to user_id;

-- plan -> routine.
alter table public.plans rename to routines;
alter table public.plan_versions rename to routine_versions;
alter table public.routine_versions rename column plan_id to routine_id;
alter table public.routine_versions rename column version to version_no;

-- workouts -> workout_sessions.
alter table public.workouts rename to workout_sessions;
alter table public.sets rename column workout_id to workout_session_id;

-- exercise_relations -> exercise_relationships.
alter table public.exercise_relations rename to exercise_relationships;
alter table public.exercise_relationships rename column relation_type to relationship_type;

-- Matching names for constraints (their indexes follow), indexes, sequences, triggers.
alter table public.exercises rename constraint exercises_id_owner_key to exercises_id_user_key;
alter table public.exercises rename constraint exercises_owner_slug_key to exercises_user_slug_key;
alter table public.exercises rename constraint exercises_owner_id_fkey to exercises_user_id_fkey;

alter table public.exercise_relationships rename constraint exercise_relations_pkey to exercise_relationships_pkey;
alter table public.exercise_relationships rename constraint exercise_relations_not_self to exercise_relationships_not_self;
alter table public.exercise_relationships rename constraint exercise_relations_owner_id_fkey to exercise_relationships_user_id_fkey;
alter table public.exercise_relationships rename constraint exercise_relations_relation_type_fkey to exercise_relationships_relationship_type_fkey;
alter table public.exercise_relationships rename constraint exercise_relations_from_exercise_id_owner_id_fkey to exercise_relationships_from_exercise_id_user_id_fkey;
alter table public.exercise_relationships rename constraint exercise_relations_to_exercise_id_owner_id_fkey to exercise_relationships_to_exercise_id_user_id_fkey;
alter index public.exercise_relations_owner_idx rename to exercise_relationships_user_idx;
alter index public.exercise_relations_to_idx rename to exercise_relationships_to_idx;

alter table public.routines rename constraint plans_pkey to routines_pkey;
alter table public.routines rename constraint plans_id_owner_key to routines_id_user_key;
alter table public.routines rename constraint plans_owner_slug_key to routines_user_slug_key;
alter table public.routines rename constraint plans_owner_id_fkey to routines_user_id_fkey;
alter table public.routines rename constraint plans_name_check to routines_name_check;
alter table public.routines rename constraint plans_slug_check to routines_slug_check;
alter sequence public.plans_id_seq rename to routines_id_seq;

alter table public.routine_versions rename constraint plan_versions_pkey to routine_versions_pkey;
alter table public.routine_versions rename constraint plan_versions_id_owner_key to routine_versions_id_user_key;
alter table public.routine_versions rename constraint plan_versions_owner_id_fkey to routine_versions_user_id_fkey;
alter table public.routine_versions rename constraint plan_versions_plan_id_owner_id_fkey to routine_versions_routine_id_user_id_fkey;
alter table public.routine_versions rename constraint plan_versions_plan_id_version_key to routine_versions_routine_id_version_no_key;
alter table public.routine_versions rename constraint plan_versions_version_check to routine_versions_version_no_check;
alter index public.plan_versions_owner_idx rename to routine_versions_user_idx;
alter sequence public.plan_versions_id_seq rename to routine_versions_id_seq;
alter trigger plan_versions_immutable on public.routine_versions rename to routine_versions_immutable;
alter trigger plan_versions_no_truncate on public.routine_versions rename to routine_versions_no_truncate;
alter trigger plan_versions_insert_through_commit on public.routine_versions rename to routine_versions_insert_through_commit;

alter table public.workout_sessions rename constraint workouts_pkey to workout_sessions_pkey;
alter table public.workout_sessions rename constraint workouts_id_owner_key to workout_sessions_id_user_key;
alter table public.workout_sessions rename constraint workouts_owner_external_id_key to workout_sessions_user_external_id_key;
alter table public.workout_sessions rename constraint workouts_owner_id_fkey to workout_sessions_user_id_fkey;
alter table public.workout_sessions rename constraint workouts_plan_version_id_owner_id_fkey to workout_sessions_plan_version_id_user_id_fkey;
alter table public.workout_sessions rename constraint workouts_source_fkey to workout_sessions_source_fkey;
alter index public.workouts_owner_performed_idx rename to workout_sessions_user_performed_idx;
alter sequence public.workouts_id_seq rename to workout_sessions_id_seq;
alter trigger workouts_keep_plan_version on public.workout_sessions rename to workout_sessions_keep_plan_version;

alter table public.sets rename constraint sets_owner_id_fkey to sets_user_id_fkey;
alter table public.sets rename constraint sets_workout_id_owner_id_fkey to sets_workout_session_id_user_id_fkey;
alter table public.sets rename constraint sets_exercise_id_owner_id_fkey to sets_exercise_id_user_id_fkey;
alter table public.sets rename constraint sets_workout_exercise_number_side_key to sets_session_exercise_number_side_key;
alter index public.sets_owner_idx rename to sets_user_idx;

-- Policies keep their name ("owners only") and now read user_id. Step 8 replaces
-- the ones whose with check needs more than the user_id test.
