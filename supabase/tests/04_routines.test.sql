-- Routine versions: edited in place until a workout uses them, then frozen.
-- Workouts link to a routine session, and the link can change later.
begin;
create extension if not exists pgtap with schema extensions;
select plan(26);

-- Rows belong to a user. The test runs as the database owner, signed in as this user.
insert into auth.users (id, email) values ('00000000-0000-0000-0000-00000000000a', 'test@example.com');
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-00000000000a"}';

-- back_squat is a starter; the other two are the user's own.
insert into exercises (slug, name, log_format, laterality)
select v.slug, v.slug, 'weight_reps', 'bilateral'
from (values ('leg_curl'), ('lateral_lunge')) as v (slug);

create function pg_temp.ex(text) returns bigint language sql as
$$ select id from public.exercises where slug = $1 $$;

create function pg_temp.body(variadic slugs text[]) returns jsonb language sql as $$
    select jsonb_build_object('sessions', jsonb_build_object(
        'Leg day', jsonb_build_object('type', 'lower', 'exercise_ids', (
            select jsonb_agg(pg_temp.ex(s) order by o) from unnest(slugs) with ordinality as u (s, o)
        ))
    ))
$$;

-- commit_routine_version ---------------------------------------------------------

select throws_like(
    $$select commit_routine_version('base', pg_temp.body('back_squat'))$$,
    'unknown routine base', 'the routine must exist'
);

insert into routines (slug, name) values ('base', 'Base phase');

select is(
    (commit_routine_version('base', pg_temp.body('back_squat', 'leg_curl'), 'first')).version_no,
    1::smallint, 'the first version is 1'
);
select is(
    (commit_routine_version('base', pg_temp.body('back_squat', 'leg_curl', 'lateral_lunge'), 'add lunges')).version_no,
    1::smallint, 'an unused version is edited in place'
);
select results_eq(
    $$select count(*)::int, max(change_note) from routine_versions$$,
    $$values (1, 'add lunges')$$, 'still one version, with the new note'
);
select results_eq(
    $$select exercise_slug from current_routine_exercises order by exercise_slug$$,
    $$values ('back_squat'), ('lateral_lunge'), ('leg_curl')$$, 'its exercises replaced'
);

select throws_like(
    $$select commit_routine_version('base', '{"sessions": {"leg": {"exercise_ids": [-5, -7]}}}')$$,
    'unknown exercise ids: {-7,-5}', 'every exercise id must exist'
);
select throws_like(
    $$select commit_routine_version('base', '{"leg": []}')$$,
    '%"sessions" object%', 'the body needs sessions'
);
select throws_like(
    $$select commit_routine_version('base', '{"sessions": {"leg": [1]}}')$$,
    '%needs an "exercise_ids" array%', 'a session needs exercise_ids'
);
select throws_like(
    $$select commit_routine_version('base', '{"sessions": {"leg": {"exercise_ids": ["squat"]}}}')$$,
    '%must be whole numbers%', 'exercise ids are numbers'
);
select throws_like(
    format($$select commit_routine_version('base', '{"sessions": {"leg": {"type": "lower", "exercise_ids": [%s], "sets": 3}}}')$$,
           pg_temp.ex('back_squat')),
    '%unknown keys in session leg: {sets}%', 'no prescription in the routine'
);
select throws_like(
    format($$select commit_routine_version('base', '{"sessions": {"Leg day": {"exercise_ids": [%s]}}}')$$,
           pg_temp.ex('back_squat')),
    'unknown session types: {"Leg day"}%', 'a session has a session type'
);
select throws_like(
    format($$select commit_routine_version('base', '{"sessions": {"leg": {"type": "lower", "exercise_ids": [%1$s, %1$s]}}}')$$,
           pg_temp.ex('back_squat')),
    '%listed twice%', 'an exercise is listed once per session'
);

select throws_like(
    $$insert into routine_versions (routine_id, version_no) select id, 3 from routines$$,
    'write routine versions with commit_routine_version()', 'direct inserts are refused'
);
select throws_like(
    $$update routine_versions set change_note = 'edited'$$,
    'routine versions are frozen%', 'versions cannot be updated directly'
);
select throws_like(
    $$delete from routine_versions$$,
    'routine versions are frozen%', 'versions cannot be deleted'
);
select throws_like(
    $$update routine_exercises set exercise_id = exercise_id$$,
    'routine_exercises rows are append-only%', 'a session''s exercises cannot be edited directly'
);

-- workouts ---------------------------------------------------------------------

select is(
    log_workout('{"performed_at": "2026-12-14T18:00-05:00", "routine": "base", "routine_session": "Leg day",
        "sets": [{"exercise": "back_squat", "set": 1, "reps": 5, "load_lb": 135, "load_type": "barbell"},
                 {"exercise": "leg_curl", "set": 1, "reps": 10, "load_lb": 60, "load_type": "machine"}]}') ->> 'status',
    'logged', 'a workout of the routine'
);
select is(
    (commit_routine_version('base', pg_temp.body('back_squat', 'lateral_lunge'), 'drop curls')).version_no,
    2::smallint, 'a used version stays; the change is a new version'
);
select results_eq(
    $$select version_no, started_on, last_used_on from current_routines$$,
    $$values (2::smallint, null::date, null::date)$$, 'the new version has no dates until a workout links to it'
);
select results_eq(
    $$select started_on, last_used_on from routine_version_dates as d
      join routine_versions as v on v.id = d.routine_version_id where v.version_no = 1$$,
    $$values ('2026-12-14'::date, '2026-12-14'::date)$$, 'version 1 dates come from its workout'
);

select lives_ok(
    $$select link_workout((select max(id) from workout_sessions),
        (select rs.id from routine_sessions as rs join routine_versions as v on v.id = rs.routine_version_id where v.version_no = 2))$$,
    'a workout can be relinked to the new version'
);
select results_eq(
    $$select exercise_slug, routine_version from set_log order by set_id$$,
    $$values ('back_squat', 2::smallint), ('leg_curl', 2::smallint)$$,
    'its sets follow the new version'
);
select lives_ok(
    $$select link_workout((select max(id) from workout_sessions), null)$$,
    'and unlinked'
);
select results_eq(
    $$select count(routine_version)::integer from set_log$$, $$values (0)$$,
    'unlinked, its sets follow no routine'
);
select hasnt_column('sets', 'routine_exercise_id', 'a set is not matched to a routine exercise');
select hasnt_column('routine_exercises', 'suggested_order', 'a session''s exercises have no order');

select * from finish();
rollback;
