-- The side of a set against the laterality of its exercise.
begin;
create extension if not exists pgtap with schema extensions;
select plan(13);

insert into auth.users (id, email) values ('00000000-0000-0000-0000-00000000000a', 'test@example.com');
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-00000000000a"}';
insert into exercises (slug, name, log_format, laterality) values
    ('slrdl', 'SLRDL', 'bodyweight_reps', 'per_side'),
    ('squat', 'Squat', 'bodyweight_reps', 'bilateral'),
    ('lunge', 'Lunge', 'bodyweight_reps', 'alternate_side');
insert into workout_sessions (session_type_id, session_date)
select id, current_date from ref_session_types where slug = 'full_body' and user_id is null;

create function pg_temp.log(exercise text, set_number int, side text) returns void language sql as $$
    insert into public.sets (workout_session_id, exercise_id, set_number, reps, side)
    select (select max(id) from public.workout_sessions), e.id, $2, 8, $3 from public.exercises as e where e.slug = $1
$$;

select lives_ok(
    $$select pg_temp.log('slrdl', n, s) from generate_series(1, 3) as n, unnest(array['left', 'right']) as s$$,
    'three per_side sets are six rows'
);
select results_eq(
    $$select count(*)::int, max(set_number), count(distinct side)::int from set_log where exercise_slug = 'slrdl'$$,
    $$values (6, 3, 2)$$, 'numbered 1 to 3 on each side'
);
select throws_ok($$select pg_temp.log('slrdl', 1, 'left')$$, '23505', null, 'a side of a set is logged once');
select lives_ok($$select pg_temp.log('slrdl', 4, 'left')$$, 'one side alone is fine');
select throws_like($$select pg_temp.log('slrdl', 5, null)$$, '%side is required%per_side', 'per_side needs a side');
select throws_ok($$select pg_temp.log('slrdl', 5, 'both')$$, '23514', null, 'a side is left or right');

select lives_ok($$select pg_temp.log('squat', 1, null)$$, 'bilateral has no side');
select throws_like($$select pg_temp.log('squat', 2, 'left')$$, '%side is not recorded%bilateral', 'bilateral refuses a side');
select throws_ok($$select pg_temp.log('squat', 1, null)$$, '23505', null, 'a set without a side is logged once');
select lives_ok($$select pg_temp.log('lunge', 1, null)$$, 'alternate_side has no side');
select throws_like($$select pg_temp.log('lunge', 2, 'right')$$, '%side is not recorded%alternate_side', 'alternate_side refuses a side');

select throws_like(
    $$update sets set side = null where side = 'left'$$, '%side is required%', 'updates are checked too'
);

select is(
    (select string_agg(column_name, ', ' order by ordinal_position) from information_schema.columns
     where table_schema = 'public' and table_name = 'set_log' and ordinal_position between 11 and 14),
    'exercise_name, side, set_id, set_number', 'set_log shows the side next to the exercise'
);

select * from finish();
rollback;
