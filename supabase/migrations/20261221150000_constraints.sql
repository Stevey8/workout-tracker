-- Step 6 of 11: constraints on existing tables.
--
-- Each is added NOT VALID (no scan, brief lock), then validated (a scan that does
-- not block writes). The new tables of step 3 got theirs inline: they start empty.

-- sets. The slot is a composite key: a set can only fill a slot of its own user.
alter table public.sets
    add constraint sets_set_type_check
        check (set_type in ('warmup', 'working', 'drop', 'amrap', 'test')) not valid,
    add constraint sets_actual_rpe_check check (actual_rpe between 1 and 10) not valid,
    add constraint sets_optional_metrics_check
        check (jsonb_typeof(optional_metrics) = 'object') not valid,
    add constraint sets_source_id_fkey foreign key (source_id)
        references public.ref_workout_sources (id) not valid,
    add constraint sets_routine_exercise_id_user_id_fkey foreign key (routine_exercise_id, user_id)
        references public.routine_exercises (id, user_id)
        on delete set null (routine_exercise_id) not valid;

-- workout_sessions
alter table public.workout_sessions
    add constraint workout_sessions_session_type_id_fkey foreign key (session_type_id)
        references public.ref_session_types (id) deferrable initially deferred not valid,
    add constraint workout_sessions_routine_session_id_user_id_fkey foreign key (routine_session_id, user_id)
        references public.routine_sessions (id, user_id)
        on delete set null (routine_session_id) not valid,
    -- Deleting a cycle unlinks the workout; the workout stays.
    add constraint workout_sessions_microcycle_id_user_id_fkey foreign key (microcycle_id, user_id)
        references public.cycles (id, user_id) on delete set null (microcycle_id) not valid,
    add constraint workout_sessions_session_date_not_null check (session_date is not null) not valid,
    add constraint workout_sessions_session_type_id_not_null check (session_type_id is not null) not valid;

-- exercise_relationships: text + CHECK replaces the ref_relation_types lookup.
-- No 'modification': it is a progression read backwards.
alter table public.exercise_relationships
    add constraint exercise_relationships_type_check check (
        relationship_type in ('progression', 'alternative', 'component')
    ) not valid,
    add constraint exercise_relationships_alternative_order check (
        relationship_type <> 'alternative' or from_exercise_id < to_exercise_id
    ) not valid,
    add constraint exercise_relationships_position_check check (
        position is null or (relationship_type = 'component' and position >= 1)
    ) not valid;

alter table public.sets validate constraint sets_exercise_id_fkey;
alter table public.sets validate constraint sets_set_type_check;
alter table public.sets validate constraint sets_actual_rpe_check;
alter table public.sets validate constraint sets_optional_metrics_check;
alter table public.sets validate constraint sets_source_id_fkey;
alter table public.sets validate constraint sets_routine_exercise_id_user_id_fkey;
alter table public.workout_sessions validate constraint workout_sessions_session_type_id_fkey;
alter table public.workout_sessions validate constraint workout_sessions_routine_session_id_user_id_fkey;
alter table public.workout_sessions validate constraint workout_sessions_microcycle_id_user_id_fkey;
alter table public.workout_sessions validate constraint workout_sessions_session_date_not_null;
alter table public.workout_sessions validate constraint workout_sessions_session_type_id_not_null;
alter table public.exercise_relationships validate constraint exercise_relationships_from_exercise_id_fkey;
alter table public.exercise_relationships validate constraint exercise_relationships_to_exercise_id_fkey;
alter table public.exercise_relationships validate constraint exercise_relationships_type_check;
alter table public.exercise_relationships validate constraint exercise_relationships_alternative_order;
alter table public.exercise_relationships validate constraint exercise_relationships_position_check;

-- NOT NULL without a full scan: Postgres uses the validated checks above.
alter table public.workout_sessions
    alter column session_date set not null,
    alter column session_type_id set not null;
alter table public.workout_sessions
    drop constraint workout_sessions_session_date_not_null,
    drop constraint workout_sessions_session_type_id_not_null;

-- The CHECK now does the lookup's job. Step 10 drops ref_relation_types.
alter table public.exercise_relationships drop constraint exercise_relationships_relationship_type_fkey;
