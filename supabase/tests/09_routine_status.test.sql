-- The routine views: what the current routine is, at a glance.
begin;
create extension if not exists pgtap with schema extensions;
select plan(5);

insert into auth.users (id, email) values
    ('00000000-0000-0000-0000-00000000000a', 'a@example.com'),
    ('00000000-0000-0000-0000-00000000000b', 'b@example.com');
insert into exercises (user_id, slug, name, log_format, laterality)
select '00000000-0000-0000-0000-00000000000a', v.slug, v.name, 'bodyweight_reps', 'bilateral'
from (values ('squat', 'Squat'), ('lunge', 'Lunge'), ('push_up', 'Push-up')) as v (slug, name);
insert into routines (user_id, slug, name) values ('00000000-0000-0000-0000-00000000000a', 'base', 'Base');

create function pg_temp.body(leg text[], upper text[]) returns jsonb language sql as $$
    select jsonb_build_object('sessions', jsonb_object_agg(s.key, jsonb_build_object('type', s.type, 'exercise_ids', (
        select coalesce(jsonb_agg(e.id order by x.o), '[]') from unnest(s.slugs) with ordinality as x (slug, o)
        inner join public.exercises as e on e.slug = x.slug))))
    from (values ('leg', 'lower', leg), ('upper', 'upper', upper)) as s (key, type, slugs)
$$;
select commit_routine_version('base', pg_temp.body('{squat}', '{push_up}'), 'First', '00000000-0000-0000-0000-00000000000a');
select log_workout(format('{"performed_at": "%sT12:00Z", "routine": "base", "routine_session": "leg", "sets": [{"exercise": "squat", "set": 1, "reps": 5}]}', d)::jsonb,
    workout_user => '00000000-0000-0000-0000-00000000000a') from (values ('2026-12-12'), ('2026-12-14')) as v (d);
select commit_routine_version('base', pg_temp.body('{lunge,squat}', '{}'), 'Second', '00000000-0000-0000-0000-00000000000a');

set local role authenticated;
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-00000000000a"}';
select results_eq(
    'select slug, name, version_no, change_note, sessions, started_on from current_routines',
    $$values ('base', 'Base', 2::smallint, 'Second', 'leg (2), upper (0)', null::date)$$,
    'current_routines: one readable row for the latest version'
);
select results_eq(
    'select session_name, session_type, exercises, exercise_names, times_done, last_session_date from current_routine_sessions order by 1',
    $$values ('leg', 'lower', 2, 'Lunge; Squat', 2, '2026-12-14'::date), ('upper', 'upper', 0, null, 0, null)$$,
    'current_routine_sessions: in order, and counts workouts of earlier versions'
);

set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-00000000000b"}';
select is_empty('select 1 from current_routines', 'another user sees no routine');
select is_empty('select 1 from current_routine_sessions', 'nor its sessions');
set local role anon;
select throws_ok('select * from current_routine_sessions', '42501', null, 'anon sees nothing');

reset role;
select * from finish();
rollback;
