-- Users and ownership: each user sees and writes only their own rows, and no row
-- can point at another user's rows, even when written by the database owner.
begin;
create extension if not exists pgtap with schema extensions;
select plan(30);

-- Two users, a and b, with the same exercise slug and plan slug.
insert into auth.users (id, email) values
    ('00000000-0000-0000-0000-00000000000a', 'a@example.com'),
    ('00000000-0000-0000-0000-00000000000b', 'b@example.com');

-- As the database owner, scripts write rows for a given user ----------------------

select lives_ok(
    $$insert into exercises (owner_id, slug, name, log_format, laterality) values
        ('00000000-0000-0000-0000-00000000000a', 'squat', 'Squat A', 'weight_reps', 'bilateral'),
        ('00000000-0000-0000-0000-00000000000b', 'squat', 'Squat B', 'weight_reps', 'bilateral'),
        ('00000000-0000-0000-0000-00000000000b', 'deadlift', 'Deadlift B', 'weight_reps', 'bilateral')$$,
    'two users can use the same exercise slug'
);
select throws_ok(
    $$insert into exercises (owner_id, slug, name, log_format, laterality)
      values ('00000000-0000-0000-0000-00000000000a', 'squat', 'Again', 'weight_reps', 'bilateral')$$,
    '23505', null, 'a slug is unique per user'
);
select is(
    owner_id_for('B@example.com'), '00000000-0000-0000-0000-00000000000b'::uuid,
    'owner_id_for finds a user by email'
);
select throws_like(
    $$select owner_id_for('nobody@example.com')$$,
    'no user with email nobody@example.com', 'owner_id_for refuses an unknown email'
);

insert into plans (owner_id, slug, name) values
    ('00000000-0000-0000-0000-00000000000a', 'base', 'Base A'),
    ('00000000-0000-0000-0000-00000000000b', 'base', 'Base B'),
    ('00000000-0000-0000-0000-00000000000b', 'b_only', 'B only');

-- The ids of each user's rows, for the tests that try to cross over.
create temp table ids as
select
    (select id from exercises where slug = 'squat' and owner_id = '00000000-0000-0000-0000-00000000000a') as a_squat,
    (select id from exercises where slug = 'squat' and owner_id = '00000000-0000-0000-0000-00000000000b') as b_squat;
grant select on ids to authenticated;

select throws_like(
    format($$select commit_plan_version('base', '{"sessions": {"leg": {"exercise_ids": [%s]}}}')$$,
           (select b_squat from ids)),
    'no plan owner: sign in, or pass plan_owner', 'without a signed-in user, the owner must be given'
);
select is(
    (commit_plan_version('base', format('{"sessions": {"leg": {"exercise_ids": [%s]}}}', (select b_squat from ids))::jsonb,
        'b v1', '00000000-0000-0000-0000-00000000000b')).version,
    1, 'a script commits a version for a given owner'
);
select throws_like(
    format($$select commit_plan_version('base', '{"sessions": {"leg": {"exercise_ids": [%s]}}}', null,
             '00000000-0000-0000-0000-00000000000a')$$, (select b_squat from ids)),
    'unknown exercise ids: %', 'a plan uses only its owner''s exercises'
);
select commit_plan_version('base', format('{"sessions": {"leg": {"exercise_ids": [%s]}}}', (select a_squat from ids))::jsonb,
    'a v1', '00000000-0000-0000-0000-00000000000a');

insert into workouts (owner_id, plan_version_id, session_key)
select '00000000-0000-0000-0000-00000000000b', plan_version_id, 'leg' from current_plans
where owner_id = '00000000-0000-0000-0000-00000000000b' and slug = 'base';
insert into sets (owner_id, workout_id, exercise_id, set_number, reps, load_lb, load_type)
select '00000000-0000-0000-0000-00000000000b', max(w.id), (select b_squat from ids), 1, 5, 225, 'barbell'
from workouts as w;

-- Even the database owner, who bypasses RLS, cannot mix two users' rows.
select throws_ok(
    $$insert into sets (owner_id, workout_id, exercise_id, set_number, reps, load_lb, load_type)
      select '00000000-0000-0000-0000-00000000000b', max(w.id), (select a_squat from ids), 2, 5, 225, 'barbell'
      from workouts as w$$,
    '23503', null, 'a set cannot use another user''s exercise'
);
select throws_ok(
    $$insert into workouts (owner_id, plan_version_id)
      select '00000000-0000-0000-0000-00000000000a', plan_version_id from current_plans
      where owner_id = '00000000-0000-0000-0000-00000000000b' and slug = 'base'$$,
    '23503', null, 'a workout cannot use another user''s plan version'
);
select throws_ok(
    $$insert into exercise_relations (owner_id, from_exercise_id, to_exercise_id, relation_type)
      select '00000000-0000-0000-0000-00000000000a', a_squat, b_squat, 'alternative' from ids$$,
    '23503', null, 'a relation cannot reach another user''s exercise'
);

-- Signed in as user a ---------------------------------------------------------------

set local role authenticated;
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-00000000000a", "role": "authenticated"}';

select results_eq(
    $$select (select count(*) from exercises)::int, (select count(*) from plans)::int,
             (select count(*) from plan_versions)::int, (select count(*) from workouts)::int,
             (select count(*) from sets)::int$$,
    $$values (1, 1, 1, 0, 0)$$,
    'a user sees only their own rows'
);
select results_eq(
    $$select (select count(*) from current_plans)::int, (select count(*) from set_log)::int,
             (select string_agg(exercise_name, ',') from current_plan_exercises)$$,
    $$values (1, 0, 'Squat A')$$,
    'the views show only their own rows too'
);
select is((select count(*)::int from ref_log_formats), 5, 'signed-in users read the lookup lists');

select lives_ok(
    $$insert into exercises (slug, name, log_format, laterality)
      values ('lunge', 'Lunge', 'weight_reps', 'per_side')$$,
    'a user adds an exercise'
);
select is(
    (select owner_id from exercises where slug = 'lunge'), '00000000-0000-0000-0000-00000000000a'::uuid,
    'a new row belongs to the signed-in user'
);
select throws_ok(
    $$insert into exercises (owner_id, slug, name, log_format, laterality)
      values ('00000000-0000-0000-0000-00000000000b', 'planted', 'Planted', 'hold', 'bilateral')$$,
    '42501', null, 'a user cannot write rows for someone else'
);
select throws_ok(
    $$update exercises set owner_id = '00000000-0000-0000-0000-00000000000b' where slug = 'lunge'$$,
    '42501', null, 'a user cannot give a row away'
);
update exercises set name = 'Changed' where name = 'Squat B';
delete from exercises where name = 'Deadlift B';

insert into workouts (session_key) values ('leg');
select throws_ok(
    $$insert into sets (workout_id, exercise_id, set_number, reps, load_lb, load_type)
      select max(w.id), (select b_squat from ids), 1, 5, 225, 'barbell' from workouts as w$$,
    '23503', null, 'a user cannot log a set of another user''s exercise'
);
select lives_ok(
    $$insert into sets (workout_id, exercise_id, set_number, reps, load_lb, load_type)
      select max(w.id), (select a_squat from ids), 1, 5, 135, 'barbell' from workouts as w$$,
    'a user logs a set of their own exercise'
);

select throws_like(
    format($$select commit_plan_version('b_only', '{"sessions": {"leg": {"exercise_ids": [%s]}}}')$$,
           (select a_squat from ids)),
    'unknown plan b_only', 'a user cannot commit to another user''s plan'
);
select throws_like(
    format($$select commit_plan_version('base', '{"sessions": {"leg": {"exercise_ids": [%s]}}}', null,
             '00000000-0000-0000-0000-00000000000b')$$, (select a_squat from ids)),
    'unknown plan base', 'passing another user as plan_owner reaches nothing'
);
select is(
    (commit_plan_version('base', format('{"sessions": {"leg": {"exercise_ids": [%s]}}}', (select a_squat from ids))::jsonb,
        'a v2')).version,
    2, 'a signed-in user commits to their own plan'
);

select throws_ok(
    $$insert into ref_load_types (id) values ('sandbag')$$,
    '42501', null, 'users cannot change the lookup lists'
);
select throws_ok(
    $$truncate sets$$, '42501', null, 'users cannot truncate, which RLS would not stop'
);
select throws_ok(
    $$select owner_id_for('b@example.com')$$, '42501', null, 'users cannot look up other users'
);

reset role;

-- Back as the database owner ---------------------------------------------------------

select results_eq(
    $$select name from exercises where owner_id = '00000000-0000-0000-0000-00000000000b' order by slug$$,
    $$values ('Deadlift B'), ('Squat B')$$,
    'another user''s rows were neither changed nor deleted'
);

select lives_ok(
    $$delete from auth.users where id = '00000000-0000-0000-0000-00000000000a'$$,
    'a user account can be deleted'
);
select results_eq(
    $$select (select count(*) from exercises where owner_id = '00000000-0000-0000-0000-00000000000a')::int
           + (select count(*) from plans where owner_id = '00000000-0000-0000-0000-00000000000a')::int
           + (select count(*) from plan_versions where owner_id = '00000000-0000-0000-0000-00000000000a')::int
           + (select count(*) from workouts where owner_id = '00000000-0000-0000-0000-00000000000a')::int
           + (select count(*) from sets where owner_id = '00000000-0000-0000-0000-00000000000a')::int$$,
    $$values (0)$$,
    'deleting an account deletes all of its rows, plan versions included'
);
select results_eq(
    $$select (select count(*) from exercises)::int, (select count(*) from plan_versions)::int,
             (select count(*) from sets)::int$$,
    $$values (2, 1, 1)$$,
    'the other user''s rows remain'
);
select throws_like(
    $$delete from plan_versions$$,
    'plan versions are immutable%', 'versions of an existing user still cannot be deleted'
);

select * from finish();
rollback;
