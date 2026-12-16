-- Constraints of exercise_relations, and deletes of exercises in use.
begin;
create extension if not exists pgtap with schema extensions;
select plan(9);

-- Rows belong to a user. The test runs as the database owner, signed in as this user.
insert into auth.users (id, email) values ('00000000-0000-0000-0000-00000000000a', 'test@example.com');
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-00000000000a"}';

insert into exercises (slug, name, log_format, laterality)
select v.slug, v.slug, 'weight_reps', 'bilateral'
from (values ('goblet_squat'), ('back_squat'), ('front_squat'), ('box_squat')) as v (slug);

create function pg_temp.ex(text) returns bigint language sql as
$$ select id from public.exercises where slug = $1 $$;

select lives_ok(
    $$insert into exercise_relations (from_exercise_id, to_exercise_id, relation_type) values
        (pg_temp.ex('goblet_squat'), pg_temp.ex('back_squat'), 'progression'),
        (pg_temp.ex('goblet_squat'), pg_temp.ex('front_squat'), 'progression'),
        (pg_temp.ex('back_squat'), pg_temp.ex('box_squat'), 'modification'),
        (pg_temp.ex('back_squat'), pg_temp.ex('goblet_squat'), 'modification')$$,
    'an exercise can have several progressions and modifications'
);

select lives_ok(
    $$insert into exercise_relations (from_exercise_id, to_exercise_id, relation_type) values
        (pg_temp.ex('front_squat'), pg_temp.ex('back_squat'), 'alternative'),
        (pg_temp.ex('back_squat'), pg_temp.ex('front_squat'), 'alternative')$$,
    'alternatives can go in both directions'
);

select lives_ok(
    $$insert into exercise_relations (from_exercise_id, to_exercise_id, relation_type)
      values (pg_temp.ex('goblet_squat'), pg_temp.ex('back_squat'), 'alternative')$$,
    'two exercises can have several relation types'
);

select throws_ok(
    $$insert into exercise_relations (from_exercise_id, to_exercise_id, relation_type)
      values (pg_temp.ex('goblet_squat'), pg_temp.ex('back_squat'), 'progression')$$,
    '23505', null, 'the same relation cannot be stored twice'
);

select throws_ok(
    $$insert into exercise_relations (from_exercise_id, to_exercise_id, relation_type)
      values (pg_temp.ex('back_squat'), pg_temp.ex('back_squat'), 'alternative')$$,
    '23514', null, 'an exercise cannot relate to itself'
);

select throws_ok(
    $$insert into exercise_relations (from_exercise_id, to_exercise_id, relation_type)
      values (pg_temp.ex('back_squat'), pg_temp.ex('front_squat'), 'variation')$$,
    '23503', null, 'relation types come from ref_relation_types'
);

select throws_ok(
    $$insert into exercise_relations (from_exercise_id, to_exercise_id, relation_type)
      values (pg_temp.ex('back_squat'), -1, 'alternative')$$,
    '23503', null, 'both exercises must exist'
);

select throws_ok(
    $$delete from exercises where slug = 'box_squat'$$,
    '23503', null, 'an exercise with relations cannot be deleted'
);

insert into workouts default values;
insert into sets (workout_id, exercise_id, set_number, reps, load_lb, load_type)
select max(w.id), pg_temp.ex('back_squat'), 1, 5, 135, 'barbell' from workouts as w;
delete from exercise_relations where pg_temp.ex('back_squat') in (from_exercise_id, to_exercise_id);
select throws_ok(
    $$delete from exercises where slug = 'back_squat'$$,
    '23503', null, 'an exercise with sets cannot be deleted'
);

select * from finish();
rollback;
