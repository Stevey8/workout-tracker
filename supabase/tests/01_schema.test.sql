-- Tables, reference and starter data, row level security and access.
begin;
create extension if not exists pgtap with schema extensions;
select plan(20);

-- Rows belong to a user. The test runs as the database owner, signed in as this user.
insert into auth.users (id, email) values ('00000000-0000-0000-0000-00000000000a', 'test@example.com');
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-00000000000a"}';

select tables_are(
    'public',
    array[
        'ref_load_types', 'ref_laterality_types', 'ref_workout_sources', 'ref_log_formats', 'ref_session_types',
        'profiles', 'exercises', 'exercise_relationships', 'exercise_notes',
        'routines', 'routine_versions', 'routine_sessions', 'routine_exercises', 'routine_schedules',
        'programs', 'cycles', 'prescriptions',
        'workout_sessions', 'sets', 'rep_max_records'
    ]
);

select results_eq(
    $$select id, array_to_string(measures, ','), load from ref_log_formats order by id$$,
    $$values
        ('bodyweight_reps', 'reps', 'optional'),
        ('cardio', 'duration_s,distance_m', 'none'),
        ('carry', 'duration_s,distance_m', 'required'),
        ('hold', 'duration_s', 'optional'),
        ('weight_reps', 'reps', 'required')$$,
    'the 5 log formats are reference data'
);

select results_eq(
    $$select (select count(*)::int from ref_load_types), (select count(*)::int from ref_laterality_types),
             (select string_agg(slug, ',') from ref_workout_sources)$$,
    $$values (13, 3, 'apple_health')$$,
    'the lookup lists are reference data; no source means manual'
);

select results_eq(
    $$select category, string_agg(slug, ',' order by sort_order) from ref_session_types
      where user_id is null group by category order by min(sort_order)$$,
    $$values
        ('strength', 'lower,upper,chest,back,shoulder,arm,core,full_body'),
        ('power', 'plyo,sprint'),
        ('cardio', 'run,bike,swim'),
        ('mobility', 'stretch,mobility_stretch,yoga')$$,
    'the 16 starter session types'
);

select results_eq(
    $$select (select string_agg(slug, ',' order by slug) from exercises where user_id is null),
             (select count(*)::int from exercise_relationships where user_id is null)$$,
    $$values ('back_squat,bench_press,bicep_curl,bodyweight_squat,deadlift,front_squat,goblet_squat,reverse_fly,shoulder_press', 3)$$,
    'the 9 starter exercises and 3 starter relationships'
);

select is(
    (select array_agg(c.relname::text order by c.relname)
     from pg_class as c join pg_namespace as n on n.oid = c.relnamespace
     where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity),
    null,
    'every table has row level security'
);

select is(
    (select count(*)::int from exercises where user_id is not null)
    + (select count(*)::int from exercise_relationships where user_id is not null)
    + (select count(*)::int from routines) + (select count(*)::int from routine_versions)
    + (select count(*)::int from workout_sessions) + (select count(*)::int from sets)
    + (select count(*)::int from profiles),
    0,
    'no user data'
);

insert into exercises (slug, name, log_format, laterality, updated_at)
values ('sample', 'Sample', 'hold', 'bilateral', '2000-01-01');
update exercises set name = 'Renamed' where slug = 'sample';
select ok(
    (select updated_at > '2000-01-01' from exercises where slug = 'sample'),
    'editing an exercise sets updated_at'
);
select is_empty(
    $$select c.relname from pg_class as c
      where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
        and exists (select 1 from pg_trigger as t where t.tgrelid = c.oid and not t.tgisinternal
                    and t.tgfoid = 'public.set_updated_at'::regproc) is distinct from
            exists (select 1 from pg_attribute as a where a.attrelid = c.oid and a.attname = 'updated_at')$$,
    'every table with updated_at keeps it current, and only those have the trigger'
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
    $$insert into routines (slug, name) values ('bad-slug', 'Bad')$$,
    '23514', null, 'routine slugs use _, not -'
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
    $$insert into workout_sessions (session_date) values (current_date)$$,
    '23502', null, 'every workout has a session type'
);

select throws_ok(
    $$insert into profiles (time_zone) values ('Mars/Olympus')$$,
    '23514', null, 'a profile''s time zone must exist'
);

-- The API roles of Supabase have grants on the public schema.
set local role anon;
select throws_ok(
    $$select count(*) from ref_log_formats$$, '42501', null, 'anon cannot read any table'
);
select throws_ok(
    $$select commit_routine_version('any', '{}')$$, '42501', null, 'anon cannot call the functions'
);
reset role;

select * from finish();
rollback;
