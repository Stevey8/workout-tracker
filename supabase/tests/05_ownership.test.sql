-- Users and ownership: each user sees and writes only their own rows plus the
-- shared starters, and no row can hang under another user's row, even when written
-- by the database owner.
begin;
create extension if not exists pgtap with schema extensions;
select plan(37);

-- Two users, a and b, with the same exercise slug and routine slug.
insert into auth.users (id, email) values
    ('00000000-0000-0000-0000-00000000000a', 'a@example.com'),
    ('00000000-0000-0000-0000-00000000000b', 'b@example.com');

-- As the database owner, scripts write rows for a given user ----------------------

select lives_ok(
    $$insert into exercises (user_id, slug, name, log_format, laterality) values
        ('00000000-0000-0000-0000-00000000000a', 'squat', 'Squat A', 'weight_reps', 'bilateral'),
        ('00000000-0000-0000-0000-00000000000b', 'squat', 'Squat B', 'weight_reps', 'bilateral'),
        ('00000000-0000-0000-0000-00000000000b', 'rack_pull', 'Rack pull B', 'weight_reps', 'bilateral')$$,
    'two users can use the same exercise slug'
);
select throws_ok(
    $$insert into exercises (user_id, slug, name, log_format, laterality)
      values ('00000000-0000-0000-0000-00000000000a', 'squat', 'Again', 'weight_reps', 'bilateral')$$,
    '23505', null, 'a slug is unique per user'
);
select throws_like(
    $$insert into exercises (user_id, slug, name, log_format, laterality)
      values ('00000000-0000-0000-0000-00000000000a', 'deadlift', 'My deadlift', 'weight_reps', 'bilateral')$$,
    'deadlift is a starter slug%', 'a user''s slug cannot repeat a starter''s'
);
select throws_like(
    $$insert into exercises (slug, name, log_format, laterality) values ('forgot_user', 'Oops', 'hold', 'bilateral')$$,
    'starter rows of exercises change only in a migration%', 'a script that forgets user_id does not create a starter'
);
select is(
    user_id_for('B@example.com'), '00000000-0000-0000-0000-00000000000b'::uuid,
    'user_id_for finds a user by email'
);
select throws_like(
    $$select user_id_for('nobody@example.com')$$,
    'no user with email nobody@example.com', 'user_id_for refuses an unknown email'
);

insert into routines (user_id, slug, name) values
    ('00000000-0000-0000-0000-00000000000a', 'base', 'Base A'),
    ('00000000-0000-0000-0000-00000000000b', 'base', 'Base B'),
    ('00000000-0000-0000-0000-00000000000b', 'b_only', 'B only');

-- The ids of each user's rows, for the tests that try to cross over.
create temp table ids as
select
    (select id from exercises where slug = 'squat' and user_id = '00000000-0000-0000-0000-00000000000a') as a_squat,
    (select id from exercises where slug = 'squat' and user_id = '00000000-0000-0000-0000-00000000000b') as b_squat,
    (select id from exercises where slug = 'deadlift' and user_id is null) as deadlift;
grant select on ids to authenticated;

create function pg_temp.body(exercise bigint) returns jsonb language sql as $$
    select jsonb_build_object('sessions', jsonb_build_object('leg', jsonb_build_object('type', 'lower', 'exercise_ids', jsonb_build_array(exercise))))
$$;

select throws_like(
    $$select commit_routine_version('base', pg_temp.body((select b_squat from ids)))$$,
    'no routine user: sign in, or pass routine_user', 'without a signed-in user, the user must be given'
);
select is(
    (commit_routine_version('base', pg_temp.body((select b_squat from ids)), 'b v1', '00000000-0000-0000-0000-00000000000b')).version_no,
    1::smallint, 'a script commits a version for a given user'
);
select throws_like(
    $$select commit_routine_version('base', pg_temp.body((select b_squat from ids)), null, '00000000-0000-0000-0000-00000000000a')$$,
    'unknown exercise ids: %', 'a routine uses only its user''s exercises'
);
select lives_ok(
    $$select commit_routine_version('base', pg_temp.body((select deadlift from ids)), 'a v1', '00000000-0000-0000-0000-00000000000a')$$,
    'or starters'
);

select log_workout('{"performed_at": "2026-12-01T18:00Z", "routine": "base", "routine_session": "leg",
    "sets": [{"exercise": "squat", "set": 1, "reps": 5, "load_lb": 225, "load_type": "barbell"}]}',
    workout_user => '00000000-0000-0000-0000-00000000000b');

-- Even the database owner, who bypasses RLS, cannot hang a row under another user's.
select throws_ok(
    $$insert into workout_sessions (user_id, session_type_id, session_date, routine_session_id)
      select '00000000-0000-0000-0000-00000000000a', session_type_id, current_date, id from routine_sessions
      where user_id = '00000000-0000-0000-0000-00000000000b'$$,
    '23503', null, 'a workout cannot link to another user''s routine session'
);
select throws_ok(
    $$insert into slot_assignments (user_id, routine_exercise_id, exercise_id, effective_from, reason)
      select '00000000-0000-0000-0000-00000000000a', id, exercise_id, current_date, 'alternative' from routine_exercises
      where user_id = '00000000-0000-0000-0000-00000000000b'$$,
    '23503', null, 'a slot assignment cannot hang under another user''s slot'
);
select set_config('tracker.committing_routine_version', 'on', true);
select throws_ok(
    $$insert into routine_sessions (user_id, routine_version_id, session_type_id, name)
      select '00000000-0000-0000-0000-00000000000a', id, (select id from ref_session_types where slug = 'lower' and user_id is null), 'sneaky'
      from routine_versions where user_id = '00000000-0000-0000-0000-00000000000b'$$,
    '23503', null, 'a routine session cannot hang under another user''s version'
);
select set_config('tracker.committing_routine_version', 'off', true);

-- Signed in as user a ---------------------------------------------------------------

set local role authenticated;
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-00000000000a", "role": "authenticated"}';

select results_eq(
    $$select (select count(*) from exercises where user_id is not null)::int, (select count(*) from exercises where user_id is null)::int,
             (select count(*) from routines)::int, (select count(*) from routine_versions)::int,
             (select count(*) from workout_sessions)::int, (select count(*) from sets)::int$$,
    $$values (1, 9, 1, 1, 0, 0)$$,
    'a user sees only their own rows, and the starters'
);
select results_eq(
    $$select (select count(*) from current_routines)::int, (select count(*) from set_log)::int,
             (select string_agg(exercise_name, ',') from current_routine_exercises)$$,
    $$values (1, 0, 'Deadlift')$$,
    'the views show only their own rows too'
);
select is((select count(*)::int from ref_session_types), 16, 'signed-in users read the starter session types');

select lives_ok(
    $$insert into exercises (slug, name, log_format, laterality)
      values ('lunge', 'Lunge', 'weight_reps', 'per_side')$$,
    'a user adds an exercise'
);
select is(
    (select user_id from exercises where slug = 'lunge'), '00000000-0000-0000-0000-00000000000a'::uuid,
    'a new row belongs to the signed-in user'
);
select throws_ok(
    $$insert into exercises (user_id, slug, name, log_format, laterality)
      values ('00000000-0000-0000-0000-00000000000b', 'planted', 'Planted', 'hold', 'bilateral')$$,
    '42501', null, 'a user cannot write rows for someone else'
);
select throws_ok(
    $$insert into exercises (user_id, slug, name, log_format, laterality)
      values (null, 'my_starter', 'Mine', 'hold', 'bilateral')$$,
    '42501', null, 'a user cannot add a starter'
);
select throws_ok(
    $$update exercises set user_id = '00000000-0000-0000-0000-00000000000b' where slug = 'lunge'$$,
    '42501', null, 'a user cannot give a row away'
);
update exercises set name = 'Changed' where name in ('Squat B', 'Deadlift');
delete from exercises where name = 'Rack pull B' or slug = 'bench_press';
select lives_ok(
    $$insert into ref_session_types (slug, name, category) values ('hike', 'Hike', 'cardio')$$,
    'a user adds a session type of their own'
);

insert into workout_sessions (session_type_id, session_date)
select id, current_date from ref_session_types where slug = 'hike';
select throws_ok(
    $$insert into sets (workout_session_id, exercise_id, set_number, reps, load_lb, load_type)
      select max(w.id), (select b_squat from ids), 1, 5, 225, 'barbell' from workout_sessions as w$$,
    '42501', null, 'a user cannot log a set of another user''s exercise'
);
select lives_ok(
    $$insert into sets (workout_session_id, exercise_id, set_number, reps, load_lb, load_type)
      select max(w.id), (select a_squat from ids), 1, 5, 135, 'barbell' from workout_sessions as w$$,
    'a user logs a set of their own exercise'
);
select lives_ok(
    $$insert into sets (workout_session_id, exercise_id, set_number, reps, load_lb, load_type)
      select max(w.id), (select deadlift from ids), 1, 5, 225, 'barbell' from workout_sessions as w$$,
    'and of a starter'
);
select throws_ok(
    $$insert into exercise_relationships (from_exercise_id, to_exercise_id, relationship_type)
      select a_squat, b_squat, 'progression' from ids$$,
    '42501', null, 'a relationship cannot reach another user''s exercise'
);
select lives_ok(
    $$insert into exercise_notes (exercise_id, notes) select deadlift, 'Hook grip' from ids$$,
    'a user keeps notes on a starter'
);

select throws_like(
    $$select commit_routine_version('b_only', pg_temp.body((select a_squat from ids)))$$,
    'unknown routine b_only', 'a user cannot commit to another user''s routine'
);
select throws_like(
    $$select commit_routine_version('base', pg_temp.body((select a_squat from ids)), null, '00000000-0000-0000-0000-00000000000b')$$,
    'unknown routine base', 'passing another user as routine_user reaches nothing'
);

select throws_ok(
    $$insert into ref_load_types (id) values ('sandbag')$$,
    '42501', null, 'users cannot change the lookup lists'
);
select throws_ok(
    $$truncate sets$$, '42501', null, 'users cannot truncate, which RLS would not stop'
);
select throws_ok(
    $$select user_id_for('b@example.com')$$, '42501', null, 'users cannot look up other users'
);

reset role;

-- Back as the database owner ---------------------------------------------------------

select results_eq(
    $$select (select string_agg(name, ',' order by slug) from exercises where user_id = '00000000-0000-0000-0000-00000000000b'),
             (select name from exercises where slug = 'deadlift'), (select count(*)::int from exercises where user_id is null)$$,
    $$values ('Rack pull B,Squat B', 'Deadlift', 9)$$,
    'another user''s rows and the starters were neither changed nor deleted'
);

select lives_ok(
    $$delete from auth.users where id = '00000000-0000-0000-0000-00000000000a'$$,
    'a user account can be deleted'
);
select results_eq(
    $$select (select count(*) from exercises where user_id = '00000000-0000-0000-0000-00000000000a')::int
           + (select count(*) from routines where user_id = '00000000-0000-0000-0000-00000000000a')::int
           + (select count(*) from routine_versions where user_id = '00000000-0000-0000-0000-00000000000a')::int
           + (select count(*) from routine_sessions where user_id = '00000000-0000-0000-0000-00000000000a')::int
           + (select count(*) from routine_exercises where user_id = '00000000-0000-0000-0000-00000000000a')::int
           + (select count(*) from workout_sessions where user_id = '00000000-0000-0000-0000-00000000000a')::int
           + (select count(*) from sets where user_id = '00000000-0000-0000-0000-00000000000a')::int
           + (select count(*) from exercise_notes where user_id = '00000000-0000-0000-0000-00000000000a')::int
           + (select count(*) from ref_session_types where user_id = '00000000-0000-0000-0000-00000000000a')::int$$,
    $$values (0)$$,
    'deleting an account deletes all of its rows, frozen versions included'
);
select results_eq(
    $$select (select count(*) from exercises)::int, (select count(*) from routine_versions)::int,
             (select count(*) from sets)::int, (select count(*) from ref_session_types)::int$$,
    $$values (11, 1, 1, 16)$$,
    'the other user''s rows and every starter remain'
);
select throws_like(
    $$delete from routine_versions$$,
    'routine versions are frozen%', 'versions of an existing user still cannot be deleted'
);

select * from finish();
rollback;
