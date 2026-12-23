-- Suggestions for a name that is not in the library: own exercises and starters.
begin;
create extension if not exists pgtap with schema extensions;
select plan(7);

insert into auth.users (id, email) values
    ('00000000-0000-0000-0000-00000000000a', 'a@example.com'),
    ('00000000-0000-0000-0000-00000000000b', 'b@example.com');
insert into exercises (user_id, slug, name, log_format, laterality) values
    ('00000000-0000-0000-0000-00000000000a', 'b_splitsquat', 'Bulgarian Split Squat', 'weight_reps', 'per_side'),
    ('00000000-0000-0000-0000-00000000000a', 'plank', 'Plank', 'hold', 'bilateral'),
    ('00000000-0000-0000-0000-00000000000a', 'lat_lunge', 'Lateral Lunge', 'weight_reps', 'alternate_side'),
    ('00000000-0000-0000-0000-00000000000a', 'squat', 'Squat', 'weight_reps', 'bilateral'),
    ('00000000-0000-0000-0000-00000000000b', 'bulgarian_squat', 'Bulgarian Squat', 'weight_reps', 'per_side');

select is(
    (select slug from suggest_exercises('b_split_squat', '00000000-0000-0000-0000-00000000000a', 1)),
    'b_splitsquat', 'a near miss of the slug comes first'
);
select is(
    (select slug from suggest_exercises('Bulgarian squat', '00000000-0000-0000-0000-00000000000a', 1)),
    'b_splitsquat', 'a match on the name comes first, whatever the case'
);
select is(
    (select count(*) from suggest_exercises('squat', '00000000-0000-0000-0000-00000000000a')),
    3::bigint, 'three suggestions by default'
);
select is(
    (select slug from suggest_exercises('goblet sqat', '00000000-0000-0000-0000-00000000000a', 1)),
    'goblet_squat', 'starters are suggested too'
);

set local role authenticated;
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-00000000000a"}';
select is(
    (select slug from suggest_exercises('bulgarian_squat', max_results => 1)),
    'b_splitsquat', 'a user gets suggestions from their own library'
);
select is_empty(
    $$select * from suggest_exercises('bulgarian_squat', '00000000-0000-0000-0000-00000000000b') where slug = 'bulgarian_squat'$$,
    'a user cannot read the library of another user'
);

set local role anon;
select throws_ok(
    $$select * from suggest_exercises('squat')$$,
    '42501', null, 'anon cannot call it'
);

reset role;
select * from finish();
rollback;
