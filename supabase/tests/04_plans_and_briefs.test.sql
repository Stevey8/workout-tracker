-- Plan versioning, briefs and the last log shown in brief_view.
begin;
create extension if not exists pgtap with schema extensions;
select plan(24);

insert into exercises (slug, name, tracking_profile_id, laterality)
select v.slug, v.slug, p.id, 'bilateral'
from (values ('back_squat'), ('leg_curl'), ('lateral_lunge')) as v (slug)
cross join tracking_profiles as p where p.slug = 'weight_reps';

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

-- create_brief ----------------------------------------------------------------

select throws_like(
    $$select create_brief('base', 'upper', '2026-12-20')$$,
    'session upper is not in plan base version 2', 'the session must be in the current version'
);

create temp table brief as select create_brief('base', 'leg', '2026-12-20') as id;

select results_eq(
    $$select plan_version_id, session_key, scheduled_for from workouts where id = (select id from brief)$$,
    $$select plan_version_id, 'leg'::text, '2026-12-20'::date from current_plans where slug = 'base'$$,
    'the workout is stamped with the current version'
);
select results_eq(
    $$select position, exercise_id, num_nonnulls(target_sets, target_reps, target_duration_s,
          target_distance_m, target_load_lb, target_load_type)
      from brief_items where workout_id = (select id from brief) order by position$$,
    $$values (1, pg_temp.ex('back_squat'), 0), (2, pg_temp.ex('leg_curl'), 0),
             (3, pg_temp.ex('lateral_lunge'), 0)$$,
    'the session''s exercises are copied in order, with empty prescriptions'
);

select throws_like(
    $$update workouts set plan_version_id = null where id = (select id from brief)$$,
    'the plan version of a workout cannot change', 'plan_version_id is never updated'
);
select lives_ok(
    $$update workouts set notes = 'felt good' where id = (select id from brief)$$,
    'other workout fields can change'
);
select throws_like(
    $$update brief_items set target_load_lb = 100 where workout_id = (select id from brief)$$,
    '%brief_items_load_pair%', 'brief items follow the load convention'
);

-- brief_view: the last log ----------------------------------------------------

-- Back squat logged on the 6th, 13th and 27th; the brief is for the 20th.
insert into workouts (performed_at) values ('2026-12-06 10:00'), ('2026-12-13 10:00'), ('2026-12-27 10:00');
insert into sets (workout_id, exercise_id, set_number, reps, load_lb, load_type)
select w.id, pg_temp.ex('back_squat'), n, 5, v.load_lb, 'barbell'
from (values ('2026-12-06'::date, 135), ('2026-12-13', 155), ('2026-12-27', 185)) as v (day, load_lb)
inner join workouts as w on w.performed_at::date = v.day
cross join generate_series(1, 2) as n;

select results_eq(
    $$select last_day, last_sets from brief_view
      where workout_id = (select id from brief) and exercise_slug = 'back_squat'$$,
    $$values ('2026-12-13'::date,
              '[{"set_number": 1, "reps": 5, "load_lb": 155, "load_type": "barbell"},
                {"set_number": 2, "reps": 5, "load_lb": 155, "load_type": "barbell"}]'::jsonb)$$,
    'the latest log on or before the brief''s day, not a later one'
);

select results_eq(
    $$select exercise_slug, last_sets from brief_view
      where workout_id = (select id from brief) and exercise_slug <> 'back_squat' order by position$$,
    $$values ('leg_curl'::text, null::jsonb), ('lateral_lunge', null)$$,
    'exercises never logged have no last log'
);

-- A workout with sets for other exercises only does not count.
insert into workouts (performed_at) values ('2026-12-19 10:00');
insert into sets (workout_id, exercise_id, set_number, reps, load_lb, load_type)
select max(id), pg_temp.ex('leg_curl'), 1, 10, 90, 'machine' from workouts;

select is(
    (select last_day from brief_view where workout_id = (select id from brief) and exercise_slug = 'back_squat'),
    '2026-12-13'::date,
    'only workouts that logged the exercise count'
);
select is(
    (select last_day from brief_view where workout_id = (select id from brief) and exercise_slug = 'leg_curl'),
    '2026-12-19'::date,
    'each exercise has its own last log'
);

select * from finish();
rollback;
