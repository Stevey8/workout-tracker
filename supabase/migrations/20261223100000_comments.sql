-- Comments on every table, every column that needs one, and the views.
-- They show in the Supabase Table Editor and API docs. Concepts and how the
-- pieces fit together are in reference/glossary.md; these say what each column holds.
-- Comments only: no data or structure changes.

-- ============================================================ shared conventions
-- user_id on a user's row: the user it belongs to (auth.users.id).
-- user_id on a table with starters: null means a starter, shared and read-only.

-- ============================================================ reference

comment on table public.ref_log_formats is
    'What a set of an exercise records. A new format over existing measures is a new row, no code change.';
comment on column public.ref_log_formats.name is 'Display name.';

comment on table public.ref_laterality_types is
    'How an exercise uses the sides of the body: bilateral, per_side, alternate_side.';
comment on column public.ref_laterality_types.description is 'What it means, with an example.';
comment on column public.ref_laterality_types.side_mode is
    'Whether sets.side is required (per_side: one row per side), optional, or must be null (none).';

comment on table public.ref_load_types is
    'Equipment that carries a set''s load, such as barbell or dumbbell_pair. Says how load_lb was counted.';
comment on column public.ref_load_types.description is 'How load_lb counts for this equipment, such as "Includes the bar".';

comment on table public.ref_workout_sources is
    'Where sets come from when not typed by hand, such as apple_health.';
comment on column public.ref_workout_sources.slug is 'Permanent name, used by log_workout.';
comment on column public.ref_workout_sources.name is 'Display name.';
comment on column public.ref_workout_sources.description is 'What the source is, and what external_id holds for it.';

comment on column public.ref_session_types.user_id is 'Owner of a type of their own. Null = starter, shared and read-only.';
comment on column public.ref_session_types.slug is 'Permanent name, such as lower or mobility_stretch. Cannot repeat a starter''s slug.';
comment on column public.ref_session_types.name is 'Display name.';
comment on column public.ref_session_types.category is 'strength, power, cardio or mobility.';
comment on column public.ref_session_types.sort_order is 'Order in lists.';
comment on column public.ref_session_types.is_archived is 'Left out of the choices for new workouts; past workouts keep it.';

-- ============================================================ library

comment on table public.exercises is
    'One specific movement, such as back_squat. Starters (user_id null) are shared by all users; the rest belong to one user. Equipment is recorded on each set, not here.';
comment on column public.exercises.user_id is 'Owner. Null = starter: shared by every user, read-only to them.';
comment on column public.exercises.slug is
    'Permanent name: lowercase letters, digits and _. Unique per user, and cannot repeat a starter''s slug.';
comment on column public.exercises.name is 'Display name, editable any time.';
comment on column public.exercises.log_format is 'What a set records (ref_log_formats): weight_reps, bodyweight_reps, carry, hold or cardio.';
comment on column public.exercises.laterality is 'bilateral, per_side or alternate_side (ref_laterality_types).';
comment on column public.exercises.cues is 'Coaching cues: the standard ones on a starter. A user adds their own in exercise_notes.';
comment on column public.exercises.is_composite is
    'A fixed sequence of parts logged as one exercise, such as forearm six ways. Its reps are rounds; its parts are in description or as component relationships.';

comment on table public.exercise_notes is
    'A user''s own notes and cues on any exercise they can use, starters included. One row per user and exercise.';
comment on column public.exercise_notes.user_id is 'The user the note belongs to.';
comment on column public.exercise_notes.exercise_id is 'A starter or one of the user''s own exercises.';
comment on column public.exercise_notes.notes is 'Free text: setup, equipment, how it felt.';
comment on column public.exercise_notes.cues is 'Extra cues, shown after the standard ones.';

comment on table public.exercise_relationships is
    'Links between two exercises: progression, alternative or component. Starter links (user_id null) are shared. Read both directions through exercise_links.';
comment on column public.exercise_relationships.user_id is 'Owner. Null = starter link between two starters.';
comment on column public.exercise_relationships.from_exercise_id is 'The easier exercise, the composite, or the smaller id of two alternatives.';
comment on column public.exercise_relationships.to_exercise_id is 'The harder exercise, the part, or the larger id of two alternatives.';
comment on column public.exercise_relationships.position is 'For a component: its place in the composite, from 1. Null otherwise.';

-- ============================================================ routines

comment on table public.routines is
    'A training template, such as base. Its content is in versions; the latest is current_routines.';
comment on column public.routines.user_id is 'Owner.';

comment on table public.routine_versions is
    'A numbered snapshot of a routine. Written only by commit_routine_version: edited in place until a workout or prescription uses it, then a new version is added.';
comment on column public.routine_versions.user_id is 'Owner.';
comment on column public.routine_versions.routine_id is 'The routine this is a version of.';
comment on column public.routine_versions.version_no is 'From 1, per routine.';
comment on column public.routine_versions.change_note is 'What changed from the previous version.';

comment on table public.routine_sessions is
    'One session of a routine version, such as leg or arm_care. Each has a session type.';
comment on column public.routine_sessions.user_id is 'Owner.';
comment on column public.routine_sessions.routine_version_id is 'The version it belongs to.';
comment on column public.routine_sessions.session_type_id is 'Its session type. Workouts that follow the session take this type.';
comment on column public.routine_sessions.name is 'Unique within the version. Notes name it to log a workout of this session.';
comment on column public.routine_sessions.notes is 'Free text about the session.';

comment on table public.routine_exercises is
    'A slot: one exercise position in a routine session. Sets of a linked workout fill it.';
comment on column public.routine_exercises.user_id is 'Owner.';
comment on column public.routine_exercises.routine_session_id is 'The session it belongs to.';
comment on column public.routine_exercises.exercise_id is 'Its default exercise. slot_assignments can swap it from a date on.';
comment on column public.routine_exercises.suggested_order is 'Order within the session, from 1. Null = any order.';

comment on table public.slot_assignments is
    'A swap of a slot''s exercise from a date on, without a new routine version. Only added to.';
comment on column public.slot_assignments.user_id is 'Owner.';
comment on column public.slot_assignments.routine_exercise_id is 'The slot.';
comment on column public.slot_assignments.exercise_id is 'The exercise it holds from effective_from on.';
comment on column public.slot_assignments.effective_from is 'First day of the swap, in the user''s time zone.';
comment on column public.slot_assignments.reason is 'progression (harder), modification (easier) or alternative.';

-- ============================================================ workouts

comment on table public.workout_sessions is
    'One workout. Has a session type, and may follow a routine session (link_workout changes that).';
comment on column public.workout_sessions.user_id is 'Owner.';
comment on column public.workout_sessions.session_type_id is
    'Its session type. Follows the routine session when linked; full_body when log_workout is given none.';
comment on column public.workout_sessions.routine_session_id is 'The routine session it followed, if any. Its sets are matched to that session''s slots.';
comment on column public.workout_sessions.session_date is 'Its date in the user''s time zone (profiles.time_zone).';
comment on column public.workout_sessions.external_id is 'Id from another source or a script, unique per user. Makes imports safe to rerun.';
comment on column public.workout_sessions.notes is 'Free text about the workout. Notes about one exercise start with its slug.';
comment on column public.workout_sessions.microcycle_id is 'The microcycle it belongs to, once programs are used.';

comment on table public.sets is
    'One set performed: the fact table. A per_side set is two rows, one per side, with the same set_number.';
comment on column public.sets.user_id is 'Owner.';
comment on column public.sets.workout_session_id is 'The workout it was done in.';
comment on column public.sets.exercise_id is 'The exercise: a starter or one of the user''s own.';
comment on column public.sets.duration_s is 'Seconds, for hold, carry and cardio.';
comment on column public.sets.distance_m is 'Metres, for carry and cardio.';
comment on column public.sets.load_lb is
    'Total external load in pounds: the bar included, both dumbbells of a pair counted. Negative = assistance. Null with a load_type = weight not known.';
comment on column public.sets.load_type is 'Equipment that carried the load (ref_load_types). Null with load_lb null = no external load.';
comment on column public.sets.set_type is 'warmup, working, drop, amrap or test. Null = not said.';
comment on column public.sets.actual_rpe is 'How hard it felt, 1 to 10.';
comment on column public.sets.notes is 'Free text about this set.';

-- ============================================================ programs (placeholders: nothing writes them yet)

comment on table public.programs is
    'A long-term training plan that groups cycles. Placeholder: nothing writes it yet.';
comment on column public.programs.user_id is 'Owner.';
comment on column public.programs.name is 'Display name.';

comment on table public.cycles is
    'A block of time in a program: macro (months), meso (weeks) or micro (usually one week). Placeholder.';
comment on column public.cycles.user_id is 'Owner.';
comment on column public.cycles.program_id is 'The program it belongs to.';
comment on column public.cycles.parent_id is 'The larger cycle it is part of, such as the meso of a micro. Null for the top level.';
comment on column public.cycles.name is 'Display name.';
comment on column public.cycles.level is 'macro, meso or micro. Cannot change once set.';
comment on column public.cycles.start_date is 'First day.';
comment on column public.cycles.end_date is 'Last day, on or after start_date.';

comment on table public.prescriptions is
    'The planned dose of one slot in one microcycle: target sets, reps, load and intensity. Placeholder.';
comment on column public.prescriptions.user_id is 'Owner.';
comment on column public.prescriptions.routine_exercise_id is 'The slot it doses. Freezes that routine version: changes then make a new version.';
comment on column public.prescriptions.microcycle_id is 'The microcycle (level micro) it applies to.';
comment on column public.prescriptions.target_sets is 'Planned sets.';
comment on column public.prescriptions.target_reps is 'Planned reps per set.';
comment on column public.prescriptions.target_load_lb is 'Planned total load in pounds, counted as sets.load_lb.';
comment on column public.prescriptions.intensity_type is 'rpe (1 to 10), rir (reps in reserve, 0 to 10) or pct_1rm (percent of one-rep max).';
comment on column public.prescriptions.intensity_value is 'The value for intensity_type. Both set or both null.';

comment on table public.rep_max_records is
    'Best lifts over time, used for percent-based targets. Only added to.';
comment on column public.rep_max_records.user_id is 'Owner.';
comment on column public.rep_max_records.exercise_id is 'A starter or one of the user''s own exercises.';
comment on column public.rep_max_records.source_set_id is 'The set it came from, if any. Set to null if that set is deleted.';
comment on column public.rep_max_records.load_lb is 'Total load in pounds, counted as sets.load_lb.';
comment on column public.rep_max_records.reps is 'Reps at that load: 1 for a one-rep max.';
comment on column public.rep_max_records.recorded_on is 'The day it was done.';
comment on column public.rep_max_records.source is 'tested (done as a max attempt) or manual (entered or estimated).';

-- ============================================================ views

comment on view public.routine_version_dates is
    'When each routine version was first and last used, from the workouts linked to it.';
comment on column public.routine_version_dates.started_on is 'Date of the first workout linked to the version. Null until one is.';
comment on column public.routine_version_dates.last_used_on is 'Date of the latest workout linked to the version.';
comment on column public.routine_version_dates.workouts is 'Number of workouts linked to the version.';

comment on column public.current_routines.version_no is 'The latest version.';
comment on column public.current_routines.started_on is 'Date of the first workout linked to this version.';
comment on column public.current_routines.last_used_on is 'Date of the latest workout linked to this version.';
comment on column public.current_routines.sessions is 'Each session with its number of slots, as text.';
comment on column public.current_routines.body is 'The version in the shape commit_routine_version takes, so scripts can tell whether anything changed.';

comment on column public.current_routine_exercises.position is 'Order within the session (suggested_order).';
comment on column public.current_routine_exercises.exercise_id is 'The slot''s exercise today, after any slot_assignments.';
comment on column public.current_routine_exercises.default_exercise_id is 'The slot''s exercise in the version, before any swap.';
comment on column public.current_routine_exercises.slot_id is 'routine_exercises.id.';

comment on column public.current_routine_sessions.times_done is 'Workouts linked to this session.';
comment on column public.current_routine_sessions.last_session_date is 'Date of the latest of them.';

comment on view public.set_log is
    'One row per set, with its workout, session type, routine session and exercise. The view to read history from.';
comment on column public.set_log.routine_slug is 'The routine the workout followed, if any.';
comment on column public.set_log.routine_version is 'Its version number.';
comment on column public.set_log.routine_session is 'The routine session the workout followed, if any.';
comment on column public.set_log.slot_id is 'The slot the set filled, if any.';
comment on column public.set_log.source is 'ref_workout_sources slug. Null = entered by hand.';

comment on column public.exercise_library.is_starter is 'True for a shared starter, false for the user''s own exercise.';
comment on column public.exercise_library.my_notes is 'The user''s own notes on it (exercise_notes).';
comment on column public.exercise_library.my_cues is 'The user''s own cues on it (exercise_notes).';

comment on column public.exercise_links.related_exercise_id is 'The exercise at the other end of the link.';
comment on column public.exercise_links.link is
    'What related is to exercise: progression (harder), modification (easier), alternative, component (a part of it) or part_of (the composite it belongs to).';
comment on column public.exercise_links.position is 'For component and part_of: the part''s place in the composite.';
