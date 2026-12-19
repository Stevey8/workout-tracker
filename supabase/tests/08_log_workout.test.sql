-- log_workout: a whole workout in one call, as the signed-in user.
begin;
create extension if not exists pgtap with schema extensions;
select plan(25);

insert into auth.users (id, email) values
    ('00000000-0000-0000-0000-00000000000a', 'a@example.com'),
    ('00000000-0000-0000-0000-00000000000b', 'b@example.com');
insert into exercises (owner_id, slug, name, log_format, laterality) values
    ('00000000-0000-0000-0000-00000000000a', 'back_squat', 'Back Squat', 'weight_reps', 'bilateral'),
    ('00000000-0000-0000-0000-00000000000a', 'split_squat', 'Split Squat', 'weight_reps', 'per_side'),
    ('00000000-0000-0000-0000-00000000000a', 'plank', 'Plank', 'hold', 'bilateral'),
    ('00000000-0000-0000-0000-00000000000b', 'bench_press', 'Bench Press', 'weight_reps', 'bilateral');
insert into plans (owner_id, slug, name) values ('00000000-0000-0000-0000-00000000000a', 'base', 'Base');
select commit_plan_version('base', '{"sessions": {"lower": {"exercise_ids": []}}}', null, '00000000-0000-0000-0000-00000000000a');

set local role authenticated;
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-00000000000a"}';

-- A good workout, with some keys changed.
create function pg_temp.w(changes jsonb default '{}') returns jsonb language sql as $$
    select '{"performed_at": "2026-11-02T23:30-05:00", "session": "lower", "notes": "squat: go for 6 reps", "sets": [
        {"exercise": "back_squat", "set": 1, "reps": 5, "load_lb": 165, "load_type": "barbell"},
        {"exercise": "split_squat", "set": 1, "side": "left", "reps": 8, "load_lb": 60, "load_type": "dumbbell_pair"},
        {"exercise": "split_squat", "set": 1, "side": "right", "reps": 7, "load_lb": 60, "load_type": "dumbbell_pair"},
        {"exercise": "plank", "set": 1, "duration_s": 60, "notes": "easy"}
    ]}'::jsonb || changes
$$;

select is(log_workout(pg_temp.w()) - 'workout_id', '{"status": "logged", "sets": 4}', 'a workout is logged');
select results_eq(
    $$select exercise_slug, set_number, side, reps, duration_s, load_lb, load_type, notes from set_log order by set_id$$,
    $$values ('back_squat', 1, null, 5, null::numeric, 165::numeric, 'barbell', null),
        ('split_squat', 1, 'left', 8, null, 60, 'dumbbell_pair', null),
        ('split_squat', 1, 'right', 7, null, 60, 'dumbbell_pair', null),
        ('plank', 1, null, null, 60, null, null, 'easy')$$, 'every set as given'
);
select results_eq(
    'select external_id, session_key, performed_at, plan_version_id, notes from workouts',
    $$values ('2026-11-02-lower', 'lower', '2026-11-03 04:30+00'::timestamptz, null::bigint, 'squat: go for 6 reps')$$,
    'no plan unless asked, identified by the date as written'
);

select is(log_workout(pg_temp.w('{"notes": "changed"}')) ->> 'status', 'already_logged', 'a second call is recognized');
select is((select notes from workouts), 'squat: go for 6 reps', 'and changes nothing');
select is(
    log_workout(pg_temp.w('{"notes": "changed", "sets": [{"exercise": "plank", "set": 1, "duration_s": 45}]}'), overwrite => true) - 'workout_id',
    '{"status": "overwritten", "sets": 1}', 'unless overwrite is set'
);
select results_eq('select w.notes, s.duration_s from workouts as w inner join sets as s on s.workout_id = w.id',
    $$values ('changed', 45::numeric)$$, 'which replaces the notes and sets');

select is(
    log_workout(pg_temp.w('{"session": "other", "sets": [{"exercise": "back_sqaut", "set": 1, "reps": 5}]}')) #>> '{unknown,0,closest,0,slug}',
    'back_squat', 'an unknown exercise returns the closest ones'
);
select is(
    log_workout(pg_temp.w('{"session": "other", "sets": [{"exercise": "bench_press", "set": 1, "reps": 5}]}')) ->> 'status',
    'unknown_exercises', 'the exercises of another user are unknown'
);

select is(log_workout(pg_temp.w('{"plan": "base", "external_id": "planned"}')) ->> 'status', 'logged', 'with a plan');
select is((select plan_version from set_log where plan_slug = 'base' limit 1), 1, 'the current version is stamped');
select throws_like($$select log_workout(pg_temp.w('{"plan": "nope", "external_id": "x"}'))$$, 'unknown plan nope', 'the plan must exist');
select throws_like($$select log_workout(pg_temp.w('{"plan": "base", "session": "upper"}'))$$, 'plan base has no session upper', 'and have the session');

select throws_like($$select log_workout(pg_temp.w('{"performed_at": "2026-11-02"}'))$$, 'performed_at must be%', 'a date alone is refused');
select throws_like($$select log_workout(pg_temp.w('{"performed_at": "2026-11-02T18:00"}'))$$, 'performed_at must be%', 'so is a time without an offset');
select throws_like($$select log_workout(pg_temp.w('{"session": null}'))$$, 'session must be%', 'session is required');
select throws_like($$select log_workout(pg_temp.w('{"sets": []}'))$$, '%non-empty "sets"%', 'so are sets');
select throws_like($$select log_workout(pg_temp.w('{"note": "x"}'))$$, 'unknown keys in workout: note', 'a misspelled workout key is refused');
select throws_like(
    $$select log_workout(pg_temp.w('{"sets": [{"exercise": "plank", "set": 1, "duration_s": 60}, {"exercise": "back_squat", "set": 1, "reps": 5, "weight": 100}]}'))$$,
    'unknown keys in set row 2: weight', 'so is a misspelled set key'
);
select throws_like(
    $$select log_workout(pg_temp.w('{"session": "bad", "sets": [{"exercise": "plank", "set": 1, "duration_s": 60}, {"exercise": "split_squat", "set": 1, "reps": 8, "load_lb": 60, "load_type": "dumbbell_pair"}]}'))$$,
    'set row 2 (split_squat): side is required%', 'an invalid set is named'
);
select is((select count(*) from workouts where session_key = 'bad'), 0::bigint, 'and nothing of the workout is saved');
select throws_like(
    $$select log_workout(pg_temp.w('{"session": "bad", "sets": [{"exercise": "plank", "set": 1, "duration_s": "long"}]}'))$$,
    'set row 1 (plank): invalid input syntax%', 'a value of the wrong type is named too'
);

select is(
    log_workout('{"performed_at": "2026-11-02T18:00Z", "session": "x", "sets": [{"exercise": "bench_press", "set": 1, "reps": 5, "load_lb": 135, "load_type": "barbell"}]}',
        workout_owner => '00000000-0000-0000-0000-00000000000b'),
    '{"status": "unknown_exercises", "unknown": [{"typed": "bench_press", "closest": []}]}',
    'a user cannot log for another user, or see their exercises'
);

set local role anon;
select throws_ok($$select log_workout('{}')$$, '42501', null, 'anon cannot call it');
reset role;
set local request.jwt.claims = '';
select throws_like($$select log_workout('{}')$$, 'no workout owner%', 'it needs an owner');

select * from finish();
rollback;
