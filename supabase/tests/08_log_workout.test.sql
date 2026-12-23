-- log_workout: a whole workout in one call, as the signed-in user.
begin;
create extension if not exists pgtap with schema extensions;
select plan(31);

insert into auth.users (id, email) values
    ('00000000-0000-0000-0000-00000000000a', 'a@example.com'),
    ('00000000-0000-0000-0000-00000000000b', 'b@example.com');
-- back_squat is a starter; the rest are the users' own.
insert into exercises (user_id, slug, name, log_format, laterality) values
    ('00000000-0000-0000-0000-00000000000a', 'split_squat', 'Split Squat', 'weight_reps', 'per_side'),
    ('00000000-0000-0000-0000-00000000000a', 'plank', 'Plank', 'hold', 'bilateral'),
    ('00000000-0000-0000-0000-00000000000b', 'incline_press', 'Incline Press', 'weight_reps', 'bilateral');
insert into routines (user_id, slug, name) values ('00000000-0000-0000-0000-00000000000a', 'base', 'Base');
select commit_routine_version('base',
    jsonb_build_object('sessions', jsonb_build_object('Leg day', jsonb_build_object('type', 'lower',
        'exercise_ids', jsonb_build_array((select id from exercises where slug = 'back_squat'))))),
    null, '00000000-0000-0000-0000-00000000000a');

set local role authenticated;
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-00000000000a"}';

-- A good workout, with some keys changed.
create function pg_temp.w(changes jsonb default '{}') returns jsonb language sql as $$
    select '{"performed_at": "2026-11-02T23:30-05:00", "type": "lower", "notes": "squat: go for 6 reps", "sets": [
        {"exercise": "back_squat", "set": 1, "reps": 5, "load_lb": 165, "load_type": "barbell"},
        {"exercise": "split_squat", "set": 1, "side": "left", "reps": 8, "load_lb": 60, "load_type": "dumbbell_pair"},
        {"exercise": "split_squat", "set": 1, "side": "right", "reps": 7, "load_lb": 60, "load_type": "dumbbell_pair"},
        {"exercise": "plank", "set": 1, "duration_s": 60, "notes": "easy"}
    ]}'::jsonb || changes
$$;

select is(log_workout(pg_temp.w()) - 'workout_session_id', '{"status": "logged", "session_type": "lower", "sets": 4}',
    'a workout is logged, a starter exercise among its own');
select results_eq(
    $$select exercise_slug, set_number, side, reps::int, duration_s, load_lb, load_type, notes, set_type, source from set_log order by set_id$$,
    $$values ('back_squat', 1, null, 5, null::int, 165::numeric, 'barbell', null, 'working', null),
        ('split_squat', 1, 'left', 8, null, 60, 'dumbbell_pair', null, 'working', null),
        ('split_squat', 1, 'right', 7, null, 60, 'dumbbell_pair', null, 'working', null),
        ('plank', 1, null, null, 60, null, null, 'easy', 'working', null)$$, 'every set as given'
);
select results_eq(
    $$select w.external_id, t.slug, w.session_date, w.performed_at, w.routine_session_id, w.notes
      from workout_sessions as w join ref_session_types as t on t.id = w.session_type_id$$,
    $$values ('2026-11-02-lower', 'lower', '2026-11-02'::date, '2026-11-03 04:30+00'::timestamptz, null::bigint, 'squat: go for 6 reps')$$,
    'no routine unless asked; the date is in the user''s time zone'
);

select is(log_workout(pg_temp.w('{"notes": "changed"}')) ->> 'status', 'already_logged', 'a second call is recognized');
select is((select notes from workout_sessions), 'squat: go for 6 reps', 'and changes nothing');
select is(
    log_workout(pg_temp.w('{"notes": "changed", "sets": [{"exercise": "plank", "set": 1, "duration_s": 45}]}'), overwrite => true) - 'workout_session_id',
    '{"status": "overwritten", "session_type": "lower", "sets": 1}', 'unless overwrite is set'
);
select results_eq('select w.notes, s.duration_s from workout_sessions as w inner join sets as s on s.workout_session_id = w.id',
    $$values ('changed', 45)$$, 'which replaces the notes and sets');

select is(
    log_workout(pg_temp.w('{"type": "core", "sets": [{"exercise": "back_sqaut", "set": 1, "reps": 5}]}')) #>> '{unknown,0,closest,0,slug}',
    'back_squat', 'an unknown exercise returns the closest ones, starters included'
);
select is(
    log_workout(pg_temp.w('{"type": "core", "sets": [{"exercise": "incline_press", "set": 1, "reps": 5}]}')) ->> 'status',
    'unknown_exercises', 'the exercises of another user are unknown'
);

-- The session type.
select is(
    log_workout(pg_temp.w('{"external_id": "no type", "sets": [{"exercise": "plank", "set": 1, "duration_s": 30}]}') - 'type') ->> 'session_type',
    'full_body', 'with neither type nor routine session, the type is full_body'
);
select throws_like($$select log_workout(pg_temp.w('{"type": "nope"}'))$$, 'unknown session type nope', 'a type must exist');
select throws_like($$select log_workout(pg_temp.w('{"session": "lower"}') - 'type')$$, '"session" and "plan" are gone%', 'the old key is refused with a pointer');

-- With a routine.
select is(log_workout(pg_temp.w('{"routine": "base", "routine_session": "Leg day", "external_id": "planned"}') - 'type') ->> 'session_type',
    'lower', 'with a routine session, the type comes from it');
select results_eq(
    $$select routine_slug, routine_version, routine_session, bool_or(slot_id is not null) from set_log
      where workout_session_id = (select id from workout_sessions where external_id = 'planned')
        and exercise_slug = 'back_squat' group by 1, 2, 3$$,
    $$values ('base', 1::smallint, 'Leg day', true)$$, 'the current version, and the set fills its slot'
);
select throws_like($$select log_workout(pg_temp.w('{"routine": "nope", "routine_session": "x", "external_id": "x"}'))$$, 'unknown routine nope', 'the routine must exist');
select throws_like($$select log_workout(pg_temp.w('{"routine": "base", "routine_session": "Arm day"}'))$$, 'routine base has no session Arm day', 'and have the session');
select throws_like($$select log_workout(pg_temp.w('{"routine": "base"}'))$$, '"routine" and "routine_session" go together', 'a routine needs its session');
select throws_like($$select log_workout(pg_temp.w('{"routine": "base", "routine_session": "Leg day", "type": "core"}'))$$,
    'routine session Leg day is of type lower, not core', 'a type that contradicts the routine session is refused');

-- Shape.
select throws_like($$select log_workout(pg_temp.w('{"performed_at": "2026-11-02"}'))$$, 'performed_at must be%', 'a date alone is refused');
select throws_like($$select log_workout(pg_temp.w('{"performed_at": "2026-11-02T18:00"}'))$$, 'performed_at must be%', 'so is a time without an offset');
select throws_like($$select log_workout(pg_temp.w('{"sets": []}'))$$, '%non-empty "sets"%', 'sets are required');
select throws_like($$select log_workout(pg_temp.w('{"note": "x"}'))$$, 'unknown keys in workout: note', 'a misspelled workout key is refused');
select throws_like(
    $$select log_workout(pg_temp.w('{"sets": [{"exercise": "plank", "set": 1, "duration_s": 60}, {"exercise": "back_squat", "set": 1, "reps": 5, "weight": 100}]}'))$$,
    'unknown keys in set row 2: weight', 'so is a misspelled set key'
);
select throws_like(
    $$select log_workout(pg_temp.w('{"type": "core", "sets": [{"exercise": "plank", "set": 1, "duration_s": 60}, {"exercise": "split_squat", "set": 1, "reps": 8, "load_lb": 60, "load_type": "dumbbell_pair"}]}'))$$,
    'set row 2 (split_squat): side is required%', 'an invalid set is named'
);
select is((select count(*) from workout_sessions where external_id like '%-core'), 0::bigint, 'and nothing of the workout is saved');
select throws_like(
    $$select log_workout(pg_temp.w('{"type": "core", "sets": [{"exercise": "plank", "set": 1, "duration_s": "long"}]}'))$$,
    'set row 1 (plank): invalid input syntax%', 'a value of the wrong type is named too'
);
select is(
    log_workout(pg_temp.w('{"external_id": "extras", "source": "apple_health", "sets": [{"exercise": "back_squat", "set": 1, "reps": 3, "load_lb": 185, "load_type": "barbell", "rpe": 8.5, "set_type": "test", "optional_metrics": {"rest_s": 180}}]}')) ->> 'status',
    'logged', 'source, rpe, set_type and optional metrics'
);
select results_eq(
    $$select source, actual_rpe, set_type, optional_metrics from set_log where workout_session_id = (select id from workout_sessions where external_id = 'extras')$$,
    $$values ('apple_health', 8.5::numeric, 'test', '{"rest_s": 180}'::jsonb)$$, 'are stored on the set'
);

select is(
    log_workout('{"performed_at": "2026-11-02T18:00Z", "sets": [{"exercise": "incline_press", "set": 1, "reps": 5, "load_lb": 135, "load_type": "barbell"}]}',
        workout_user => '00000000-0000-0000-0000-00000000000b') ->> 'status',
    'unknown_exercises', 'a user cannot log for another user, or see their exercises'
);

set local role anon;
select throws_ok($$select log_workout('{}')$$, '42501', null, 'anon cannot call it');
reset role;
set local request.jwt.claims = '';
select throws_like($$select log_workout('{}')$$, 'no workout user%', 'it needs a user');

select * from finish();
rollback;
