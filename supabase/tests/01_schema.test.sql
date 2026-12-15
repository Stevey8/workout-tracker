-- Tables, reference data, row level security and access.
begin;
create extension if not exists pgtap with schema extensions;
select plan(12);

select tables_are(
    'public',
    array[
        'load_types', 'laterality_types', 'relation_types', 'tracking_profiles', 'exercises', 'exercise_relations', 'plans',
        'plan_versions', 'workouts', 'brief_items', 'sets'
    ]
);

select results_eq(
    $$select slug, reps_mode::text, duration_mode::text, distance_mode::text, load_mode::text
      from tracking_profiles order by id$$,
    $$values
        ('weight_reps', 'required', 'none', 'none', 'required'),
        ('bodyweight_reps', 'required', 'none', 'none', 'optional'),
        ('carry', 'none', 'optional', 'optional', 'required'),
        ('hold', 'none', 'required', 'none', 'optional'),
        ('cardio', 'none', 'optional', 'optional', 'none')$$,
    'the 5 tracking profiles are reference data'
);

select results_eq(
    $$select (select count(*)::int from load_types), (select count(*)::int from laterality_types),
             (select count(*)::int from relation_types)$$,
    $$values (12, 3, 3)$$,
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
    + (select count(*)::int from workouts) + (select count(*)::int from brief_items)
    + (select count(*)::int from sets),
    0,
    'no seed data'
);

insert into exercises (slug, name, tracking_profile_id, laterality, updated_at)
select 'sample', 'Sample', id, 'bilateral', '2000-01-01' from tracking_profiles where slug = 'hold';
update exercises set name = 'Renamed' where slug = 'sample';
select ok(
    (select updated_at > '2000-01-01' from exercises where slug = 'sample'),
    'editing an exercise sets updated_at'
);

select throws_ok(
    $$insert into exercises (slug, name, tracking_profile_id, laterality)
      select 'Bad Slug', 'Bad', id, 'bilateral' from tracking_profiles limit 1$$,
    '23514', null, 'exercise slugs are lowercase'
);

select throws_ok(
    $$insert into exercises (slug, name, tracking_profile_id)
      select 'no_laterality', 'No laterality', id from tracking_profiles limit 1$$,
    '23502', null, 'laterality is required'
);

-- Lookup values change with rows, and a rename reaches the rows that use it.
insert into load_types (id) values ('sandbag');
select lives_ok(
    $$update exercises set laterality = 'per_side' where slug = 'sample'$$,
    'a lookup value can be used'
);
update laterality_types set id = 'unilateral' where id = 'per_side';
select is(
    (select laterality from exercises where slug = 'sample'), 'unilateral',
    'renaming a lookup value updates the rows that use it'
);

-- The API roles of Supabase have grants on the public schema.
set local role anon;
select is((select count(*)::int from tracking_profiles), 0, 'anon sees no rows');
select throws_ok(
    $$select create_brief('any', 'any')$$, '42501', null, 'anon cannot call the functions'
);
reset role;

select * from finish();
rollback;
