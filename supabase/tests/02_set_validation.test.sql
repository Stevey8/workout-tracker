-- Sets are checked against the log format of their exercise.
-- Table-driven: each row of `cases` is one set, run by the single query below.
begin;
create extension if not exists pgtap with schema extensions;
select no_plan();

-- Rows belong to a user. The test runs as the database owner, signed in as this user.
insert into auth.users (id, email) values ('00000000-0000-0000-0000-00000000000a', 'test@example.com');
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-00000000000a"}';

-- back_squat is a starter exercise (weight_reps, bilateral): every user can log it.
insert into exercises (slug, name, log_format, laterality)
values
    ('bulgarian_split_squat', 'Bulgarian split squat', 'weight_reps', 'per_side'),
    ('band_pull_apart', 'Band pull-apart', 'weight_reps', 'bilateral'),
    ('push_up', 'Push-up', 'bodyweight_reps', 'bilateral'),
    ('dip', 'Dip', 'bodyweight_reps', 'bilateral'),
    ('assisted_pull_up', 'Assisted pull-up', 'bodyweight_reps', 'bilateral'),
    ('farmers_walk', 'Farmer''s walk', 'carry', 'bilateral'),
    ('kb_waiter_walk', 'KB waiter walk', 'carry', 'per_side'),
    ('plank', 'Plank', 'hold', 'bilateral'),
    ('run', 'Run', 'cardio', 'bilateral');

insert into workout_sessions (session_type_id, session_date, notes)
select id, current_date, 'set validation' from ref_session_types where slug = 'full_body' and user_id is null;

-- error: null when the set must be accepted, else a LIKE pattern of the error.
create temp table cases (
    label text, exercise text, reps int, duration_s numeric, distance_m numeric,
    load_lb numeric, load_type text, notes text, error text
);
insert into cases values
    -- weight_reps: reps and load required
    ('weight_reps: back squat 165 barbell', 'back_squat', 5, null, null, 165, 'barbell', null, null),
    ('weight_reps: bulgarian split squat 60 dumbbell pair', 'bulgarian_split_squat', 8, null, null, 60, 'dumbbell_pair', null, null),
    ('weight_reps: band pull-apart, resistance unknown', 'band_pull_apart', 15, null, null, null, 'band', null, null),
    ('weight_reps: band pull-apart, 15 lb band', 'band_pull_apart', 15, null, null, 15, 'band', null, null),
    ('weight_reps: back squat, weight not known', 'back_squat', 5, null, null, null, 'barbell', null, null),
    ('weight_reps: back squat without load', 'back_squat', 5, null, null, null, null, null, '%load is required%'),
    ('weight_reps: back squat without reps', 'back_squat', null, 30, null, 165, 'barbell', null, '%duration_s is not recorded%'),
    ('weight_reps: back squat with duration', 'back_squat', 5, 30, null, 165, 'barbell', null, '%duration_s is not recorded%'),
    -- bodyweight_reps: reps required, load optional
    ('bodyweight_reps: push-up, bodyweight', 'push_up', 20, null, null, null, null, null, null),
    ('bodyweight_reps: dip with 25 lb belt', 'dip', 10, null, null, 25, 'weighted_vest_or_belt', null, null),
    ('bodyweight_reps: assisted pull-up, 40 lb machine assist', 'assisted_pull_up', 8, null, null, -40, 'machine', null, null),
    ('bodyweight_reps: push-up without reps', 'push_up', null, 30, null, null, null, null, '%duration_s is not recorded%'),
    ('bodyweight_reps: push-up with distance', 'push_up', 10, null, 5, null, null, null, '%distance_m is not recorded%'),
    -- carry: load required, duration and distance optional, at least one measure
    ('carry: farmer''s walk 140 dumbbell pair, 40 s', 'farmers_walk', null, 40, null, 140, 'dumbbell_pair', null, null),
    ('carry: KB waiter walk 15 kettlebell, 20 m, plate in notes', 'kb_waiter_walk', null, null, 20, 15, 'kettlebell_single', '10 lb plate hung from elbow', null),
    ('carry: duration and distance', 'farmers_walk', null, 40, 30, 140, 'dumbbell_pair', null, null),
    ('carry: farmer''s walk without load', 'farmers_walk', null, 40, null, null, null, null, '%load is required%'),
    ('carry: farmer''s walk with reps', 'farmers_walk', 10, 40, null, 140, 'dumbbell_pair', null, '%reps is not recorded%'),
    ('carry: neither duration nor distance', 'farmers_walk', null, null, null, 140, 'dumbbell_pair', null, '%sets_has_measure%'),
    -- hold: duration required, load optional
    ('hold: plank 60 s', 'plank', null, 60, null, null, null, null, null),
    ('hold: plank 60 s with 25 lb vest', 'plank', null, 60, null, 25, 'weighted_vest_or_belt', null, null),
    ('hold: plank without duration', 'plank', null, null, 10, null, null, null, '%distance_m is not recorded%'),
    ('hold: plank with reps', 'plank', 10, 60, null, null, null, null, '%reps is not recorded%'),
    -- cardio: duration and distance optional, no load
    ('cardio: run 5000 m', 'run', null, null, 5000, null, null, null, null),
    ('cardio: run 20 min', 'run', null, 1200, null, null, null, null, null),
    ('cardio: run with a weighted vest', 'run', null, null, 5000, 20, 'weighted_vest_or_belt', null, '%load is not recorded%'),
    ('cardio: run with reps', 'run', 10, null, 5000, null, null, null, '%reps is not recorded%'),
    ('hold: plank with no measure', 'plank', null, null, null, null, null, null, '%sets_has_measure%'),
    ('weight_reps: back squat with no measure', 'back_squat', null, null, null, 165, 'barbell', null, '%sets_has_measure%'),
    ('cardio: run with no measure', 'run', null, null, null, null, null, null, '%sets_has_measure%'),
    -- load convention, for every format
    ('load: zero load', 'back_squat', 5, null, null, 0, 'barbell', null, '%sets_load_lb_not_zero%'),
    ('load: load without load_type', 'push_up', 10, null, null, 25, null, null, '%sets_load_lb_needs_type%'),
    ('load: a vest of unknown weight', 'push_up', 10, null, null, null, 'weighted_vest_or_belt', null, null);

select case
    when c.error is null then lives_ok(c.statement, c.label)
    else throws_like(c.statement, c.error, c.label)
end
from (
    select
        cases.*,
        format(
            'insert into sets (workout_session_id, exercise_id, set_number, reps, duration_s, '
            'distance_m, load_lb, load_type, notes, side) values ('
            '(select max(id) from workout_sessions), (select id from exercises where slug = %L), '
            '%s, %L, %L, %L, %L, %L, %L, '
            '(select ''left'' from exercises where slug = %1$L and laterality = ''per_side''))',
            exercise, row_number() over (), reps, duration_s, distance_m, load_lb, load_type, notes
        ) as statement,
        row_number() over () as n
    from cases
) as c
order by c.n;

-- Updates are checked too.
select throws_like(
    $$update sets set load_lb = null, load_type = null
      where exercise_id = (select id from exercises where slug = 'back_squat')$$,
    '%load is required%',
    'updates are checked against the log format'
);

-- Rules come from the rows of the lookup lists, not from names in code.
select lives_ok(
    $$update ref_load_types set id = 'resistance_band' where id = 'band'$$,
    'renaming band keeps its sets valid'
);
select is(
    (select count(*)::int from sets where load_type = 'resistance_band' and load_lb is null), 1,
    'sets follow the renamed load type'
);
insert into ref_log_formats (id, name, measures, load) values ('erg', 'Erg', '{distance_m,reps}', 'none');
insert into exercises (slug, name, log_format, laterality) values ('ski_erg', 'Ski erg', 'erg', 'bilateral');
select lives_ok(
    $$insert into sets (workout_session_id, exercise_id, set_number, reps, distance_m)
      select max(w.id), (select id from exercises where slug = 'ski_erg'), 1, 30, 500 from workout_sessions as w$$,
    'a new format needs no code'
);
select throws_ok(
    $$insert into ref_log_formats (id, name, measures, load) values ('bad', 'Bad', '{weight}', 'none')$$,
    '23514', null, 'a format can only record measures that exist'
);

select * from finish();
rollback;
