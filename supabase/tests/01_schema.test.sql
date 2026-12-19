-- Tables, reference data, row level security and access.
begin;
create extension if not exists pgtap with schema extensions;
select plan(16);

-- Rows belong to a user. The test runs as the database owner, signed in as this user.
insert into auth.users (id, email) values ('00000000-0000-0000-0000-00000000000a', 'test@example.com');
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-00000000000a"}';

select tables_are(
    'public',
    array[
        'ref_load_types', 'ref_laterality_types', 'ref_relation_types', 'ref_workout_sources',
        'ref_log_formats', 'exercises', 'exercise_relations', 'plans',
        'plan_versions', 'workouts', 'sets'
    ]
);

select results_eq(
    $$select id, reps_mode::text, duration_mode::text, distance_mode::text, load_mode::text
      from ref_log_formats order by array_position(
          array['weight_reps', 'bodyweight_reps', 'carry', 'hold', 'cardio', 'routine'], id)$$,
    $$values
        ('weight_reps', 'required', 'none', 'none', 'required'),
        ('bodyweight_reps', 'required', 'none', 'none', 'optional'),
        ('carry', 'none', 'optional', 'optional', 'required'),
        ('hold', 'none', 'required', 'none', 'optional'),
        ('cardio', 'none', 'optional', 'optional', 'none'),
        ('routine', 'required', 'none', 'none', 'optional')$$,
    'the 6 log formats are reference data'
);

select results_eq(
    $$select (select count(*)::int from ref_load_types), (select count(*)::int from ref_laterality_types),
             (select count(*)::int from ref_relation_types), (select count(*)::int from ref_workout_sources),
             (select count(*)::int from ref_load_types where load_lb_optional)$$,
    $$values (13, 3, 3, 2, 13)$$,
    'the lookup lists are reference data'
);

select is(
    (select array_agg(c.relname::text order by c.relname)
     from pg_class as c join pg_namespace as n on n.oid = c.relnamespace
     where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity),
    null,
    'every table has row level security'
);

select is(
    (select count(*)::int from exercises) + (select count(*)::int from exercise_relations)
    + (select count(*)::int from plans) + (select count(*)::int from plan_versions)
    + (select count(*)::int from workouts)
    + (select count(*)::int from sets),
    0,
    'no seed data'
);

insert into exercises (slug, name, log_format, laterality, updated_at)
values ('sample', 'Sample', 'hold', 'bilateral', '2000-01-01');
update exercises set name = 'Renamed' where slug = 'sample';
select ok(
    (select updated_at > '2000-01-01' from exercises where slug = 'sample'),
    'editing an exercise sets updated_at'
);

select throws_ok(
    $$insert into exercises (slug, name, log_format, laterality)
      values ('Bad Slug', 'Bad', 'hold', 'bilateral')$$,
    '23514', null, 'exercise slugs are lowercase'
);

select throws_ok(
    $$insert into exercises (slug, name, log_format, laterality)
      values ('bad-slug', 'Bad', 'hold', 'bilateral')$$,
    '23514', null, 'exercise slugs use _, not -'
);

select throws_ok(
    $$insert into plans (slug, name) values ('bad-slug', 'Bad')$$,
    '23514', null, 'plan slugs use _, not -'
);

select throws_ok(
    $$insert into exercises (slug, name, log_format)
      values ('no_laterality', 'No laterality', 'hold')$$,
    '23502', null, 'laterality is required'
);

-- Lookup values change with rows, and a rename reaches the rows that use it.
insert into ref_load_types (id) values ('sandbag');
select lives_ok(
    $$update exercises set laterality = 'per_side' where slug = 'sample'$$,
    'a lookup value can be used'
);
update ref_laterality_types set id = 'unilateral' where id = 'per_side';
select is(
    (select laterality from exercises where slug = 'sample'), 'unilateral',
    'renaming a lookup value updates the rows that use it'
);
update ref_log_formats set id = 'isometric' where id = 'hold';
select is(
    (select log_format from exercises where slug = 'sample'), 'isometric',
    'renaming a log format updates the exercises that use it'
);

select throws_ok(
    $$insert into workouts (source) values ('strava')$$,
    '23503', null, 'workout sources come from ref_workout_sources'
);

-- The API roles of Supabase have grants on the public schema.
set local role anon;
select throws_ok(
    $$select count(*) from ref_log_formats$$, '42501', null, 'anon cannot read any table'
);
select throws_ok(
    $$select commit_plan_version('any', '{}')$$, '42501', null, 'anon cannot call the functions'
);
reset role;

select * from finish();
rollback;
