-- exercise_relationships: progression one way, alternative once, starters shared.
begin;
create extension if not exists pgtap with schema extensions;
select plan(15);

-- Rows belong to a user. The test runs as the database owner, signed in as this user.
insert into auth.users (id, email) values ('00000000-0000-0000-0000-00000000000a', 'test@example.com');
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-00000000000a"}';

insert into exercises (slug, name, log_format, laterality)
select v.slug, v.slug, 'weight_reps', 'bilateral'
from (values ('box_squat'), ('pause_squat'), ('safety_bar_squat'), ('zercher_squat')) as v (slug);

create function pg_temp.ex(text) returns bigint language sql as
$$ select id from public.exercises where slug = $1 $$;
create function pg_temp.rel(a text, b text, kind text) returns text language sql as $$
    select format('insert into exercise_relationships (from_exercise_id, to_exercise_id, relationship_type) values (%s, %s, %L)',
        pg_temp.ex(a), pg_temp.ex(b), kind)
$$;

select lives_ok(
    pg_temp.rel('box_squat', 'pause_squat', 'progression') || ';' || pg_temp.rel('box_squat', 'safety_bar_squat', 'progression'),
    'an exercise can have several progressions'
);
select lives_ok(
    pg_temp.rel('pause_squat', 'back_squat', 'progression'),
    'a user links their own exercise to a starter'
);
select lives_ok(
    format('insert into exercise_relationships (from_exercise_id, to_exercise_id, relationship_type) values (%s, %s, ''alternative'')',
        least(pg_temp.ex('safety_bar_squat'), pg_temp.ex('zercher_squat')), greatest(pg_temp.ex('safety_bar_squat'), pg_temp.ex('zercher_squat'))),
    'an alternative is stored once, smaller id first'
);
select throws_ok(
    format('insert into exercise_relationships (from_exercise_id, to_exercise_id, relationship_type) values (%s, %s, ''alternative'')',
        greatest(pg_temp.ex('box_squat'), pg_temp.ex('zercher_squat')), least(pg_temp.ex('box_squat'), pg_temp.ex('zercher_squat'))),
    '23514', null, 'not larger id first'
);
select lives_ok(
    pg_temp.rel('box_squat', 'pause_squat', 'component'),
    'two exercises can have several relationship types'
);
select throws_ok(
    pg_temp.rel('box_squat', 'pause_squat', 'progression'),
    '23505', null, 'the same relationship cannot be stored twice'
);
select throws_ok(
    pg_temp.rel('box_squat', 'box_squat', 'progression'),
    '23514', null, 'an exercise cannot relate to itself'
);
select throws_ok(
    pg_temp.rel('pause_squat', 'box_squat', 'modification'),
    '23514', null, 'no modification type: it is a progression read backwards'
);
select throws_ok(
    $$insert into exercise_relationships (from_exercise_id, to_exercise_id, relationship_type)
      values ((select id from exercises where slug = 'box_squat'), -1, 'progression')$$,
    '23503', null, 'both exercises must exist'
);
select throws_like(
    pg_temp.rel('goblet_squat', 'back_squat', 'progression'),
    'this progression is already a starter relationship', 'a user row cannot repeat a starter row'
);

select results_eq(
    $$select l.link, t.slug from exercise_links as l join exercises as t on t.id = l.related_exercise_id
      where l.exercise_id = (select id from exercises where slug = 'back_squat') order by 1, 2$$,
    $$values ('alternative', 'front_squat'), ('modification', 'goblet_squat'), ('modification', 'pause_squat')$$,
    'exercise_links reads progressions backwards as modifications, starters and own together'
);
select results_eq(
    $$select l.link, t.slug from exercise_links as l join exercises as t on t.id = l.related_exercise_id
      where l.exercise_id = (select id from exercises where slug = 'zercher_squat')$$,
    $$values ('alternative', 'safety_bar_squat')$$,
    'an alternative reads from both ends'
);

select throws_ok(
    $$delete from exercises where slug = 'safety_bar_squat'$$,
    '23503', null, 'an exercise with relationships cannot be deleted'
);

insert into workout_sessions (session_type_id, session_date)
select id, current_date from ref_session_types where slug = 'lower' and user_id is null;
insert into sets (workout_session_id, exercise_id, set_number, reps, load_lb, load_type)
select max(w.id), pg_temp.ex('zercher_squat'), 1, 5, 135, 'barbell' from workout_sessions as w;
delete from exercise_relationships where pg_temp.ex('zercher_squat') in (from_exercise_id, to_exercise_id);
select throws_ok(
    $$delete from exercises where slug = 'zercher_squat'$$,
    '23503', null, 'an exercise with sets cannot be deleted'
);
select throws_like(
    $$delete from exercises where slug = 'front_squat'$$,
    'starter rows of exercises change only in a migration%', 'a starter cannot be deleted outside a migration'
);

select * from finish();
rollback;
