-- Plan versioning, and workouts stamped with a version.
begin;
create extension if not exists pgtap with schema extensions;
select plan(16);

insert into exercises (slug, name, tracking_profile_id, laterality)
select v.slug, v.slug, p.id, 'bilateral'
from (values ('back_squat'), ('leg_curl'), ('lateral_lunge')) as v (slug)
cross join ref_tracking_profiles as p where p.slug = 'weight_reps';

create function pg_temp.ex(text) returns bigint language sql as
$$ select id from public.exercises where slug = $1 $$;

create function pg_temp.body(variadic slugs text[]) returns jsonb language sql as $$
    select jsonb_build_object('sessions', jsonb_build_object(
        'leg', jsonb_build_object('exercise_ids', (
            select jsonb_agg(pg_temp.ex(s) order by o) from unnest(slugs) with ordinality as u (s, o)
        ))
    ))
$$;

-- commit_plan_version ---------------------------------------------------------

select throws_like(
    $$select commit_plan_version('base', pg_temp.body('back_squat'))$$,
    'unknown plan base', 'the plan must exist'
);

insert into plans (slug, name) values ('base', 'Base phase');

select is(
    (commit_plan_version('base', pg_temp.body('back_squat', 'leg_curl'), 'first')).version,
    1, 'the first version is 1'
);
select is(
    (commit_plan_version('base', pg_temp.body('back_squat', 'leg_curl', 'lateral_lunge'), 'add lunges')).version,
    2, 'the next version is 2'
);

select throws_like(
    $$select commit_plan_version('base', '{"sessions": {"leg": {"exercise_ids": [-5, -7]}}}')$$,
    'unknown exercise ids: {-7,-5}', 'every exercise id must exist'
);
select throws_like(
    $$select commit_plan_version('base', '{"leg": []}')$$,
    '%"sessions" object%', 'the body needs sessions'
);
select throws_like(
    $$select commit_plan_version('base', '{"sessions": {"leg": [1]}}')$$,
    '%needs an "exercise_ids" array%', 'a session needs exercise_ids'
);
select throws_like(
    $$select commit_plan_version('base', '{"sessions": {"leg": {"exercise_ids": ["squat"]}}}')$$,
    '%must be whole numbers%', 'exercise ids are numbers'
);
select throws_like(
    format($$select commit_plan_version('base', '{"sessions": {"leg": {"exercise_ids": [%s], "sets": 3}}}')$$,
           pg_temp.ex('back_squat')),
    '%unknown keys in session leg: {sets}%', 'no prescription in the plan'
);
select throws_like(
    format($$select commit_plan_version('base', '{"sessions": {"Leg Day": {"exercise_ids": [%s]}}}')$$,
           pg_temp.ex('back_squat')),
    '%must be a lowercase slug%', 'session keys are slugs'
);
select throws_like(
    format($$select commit_plan_version('base', '{"sessions": {"leg": {"exercise_ids": [%1$s, %1$s]}}}')$$,
           pg_temp.ex('back_squat')),
    '%listed twice%', 'an exercise is listed once per session'
);

select throws_like(
    $$insert into plan_versions (plan_id, version, body)
      select id, 3, '{"sessions": {}}' from plans$$,
    'write plan versions with commit_plan_version()', 'direct inserts are refused'
);
select throws_like(
    $$update plan_versions set change_note = 'edited'$$,
    'plan versions are immutable%', 'versions cannot be updated'
);
select throws_like(
    $$delete from plan_versions$$,
    'plan versions are immutable%', 'versions cannot be deleted'
);

select results_eq(
    $$select version, change_note from current_plans where slug = 'base'$$,
    $$values (2, 'add lunges')$$,
    'current_plans shows the latest version'
);

-- workouts --------------------------------------------------------------------

create temp table workout as
with w as (
    insert into workouts (plan_version_id, session_key, scheduled_for)
    select plan_version_id, 'leg', '2026-12-20' from current_plans where slug = 'base'
    returning id
)
select id from w;

select throws_like(
    $$update workouts set plan_version_id = null where id = (select id from workout)$$,
    'the plan version of a workout cannot change', 'plan_version_id is never updated'
);
select lives_ok(
    $$update workouts set notes = 'felt good' where id = (select id from workout)$$,
    'other workout fields can change'
);

select * from finish();
rollback;
