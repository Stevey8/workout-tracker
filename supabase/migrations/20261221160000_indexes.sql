-- Step 7 of 11: an index for every foreign key and user_id.
--
-- Already covered by the leading column of an existing index, so not repeated here:
--   exercises.user_id                     exercises_user_slug_key (user_id, slug)
--   exercise_relationships.user_id        exercise_relationships_user_from_to_type_key
--   exercise_relationships.to_exercise_id exercise_relationships_to_idx
--   routines.user_id                      routines_user_slug_key (user_id, slug)
--   routine_versions.routine_id           routine_versions_routine_id_version_no_key
--   routine_versions.user_id              routine_versions_user_idx
--   routine_sessions.routine_version_id   routine_sessions_version_name_key
--   routine_exercises.routine_session_id  routine_exercises_session_exercise_key
--   slot_assignments.routine_exercise_id  slot_assignments_slot_date_key
--   prescriptions.routine_exercise_id     prescriptions_slot_micro_key
--   ref_session_types.user_id             ref_session_types_user_slug_key
--   exercise_notes.user_id                exercise_notes_user_exercise_key
--   workout_sessions.user_id              workout_sessions_user_performed_idx
--   sets.workout_session_id               sets_session_exercise_number_side_key
--   sets.user_id, sets.exercise_id        their own indexes
--   rep_max_records.source_set_id         rep_max_records_source_set_key
--   profiles.id                           its primary key
--
-- Plain CREATE INDEX: migrations run in a transaction, where CONCURRENTLY is not
-- allowed. At this database's size the lock lasts well under a second.

create index exercises_log_format_idx on public.exercises (log_format);
create index exercises_laterality_idx on public.exercises (laterality);
create index exercise_relationships_from_idx on public.exercise_relationships (from_exercise_id);
create index exercise_notes_exercise_idx on public.exercise_notes (exercise_id);

create index routine_sessions_user_idx on public.routine_sessions (user_id);
create index routine_sessions_session_type_idx on public.routine_sessions (session_type_id);
create index routine_exercises_user_idx on public.routine_exercises (user_id);
create index routine_exercises_exercise_idx on public.routine_exercises (exercise_id);
create index slot_assignments_user_idx on public.slot_assignments (user_id);
create index slot_assignments_exercise_idx on public.slot_assignments (exercise_id);

create index programs_user_idx on public.programs (user_id);
create index cycles_user_idx on public.cycles (user_id);
create index cycles_program_idx on public.cycles (program_id);
create index cycles_parent_idx on public.cycles (parent_id);
create index prescriptions_user_idx on public.prescriptions (user_id);
create index prescriptions_microcycle_idx on public.prescriptions (microcycle_id);

create index workout_sessions_user_date_idx on public.workout_sessions (user_id, session_date);
create index workout_sessions_session_type_idx on public.workout_sessions (session_type_id);
create index workout_sessions_routine_session_idx on public.workout_sessions (routine_session_id);
create index workout_sessions_microcycle_idx on public.workout_sessions (microcycle_id);

create index sets_routine_exercise_idx on public.sets (routine_exercise_id);
create index sets_source_idx on public.sets (source_id);
create index sets_load_type_idx on public.sets (load_type);

create index rep_max_records_user_idx on public.rep_max_records (user_id);
create index rep_max_records_exercise_idx on public.rep_max_records (exercise_id);
