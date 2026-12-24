-- Routine schedules: a plan of any shape per period, with session names checked
-- against the routine's current version, and what was done in the period.
begin;
create extension if not exists pgtap with schema extensions;
select plan(24);

insert into auth.users (id, email) values
    ('00000000-0000-0000-0000-00000000000a', 'a@example.com'),
    ('00000000-0000-0000-0000-00000000000b', 'b@example.com');
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-00000000000a"}';

insert into exercises (slug, name, log_format, laterality)
values ('squat', 'Squat', 'bodyweight_reps', 'bilateral');
insert into routines (slug, name) values ('base', 'By myself'), ('friends', 'With friends');

-- A routine body from session names and types, every session with the squat.
create function pg_temp.body(variadic sessions text[]) returns jsonb language sql as $$
    select jsonb_build_object('sessions', jsonb_object_agg(split_part(s, ':', 1), jsonb_build_object(
        'type', split_part(s, ':', 2),
        'exercise_ids', jsonb_build_array((select id from public.exercises where slug = 'squat')))))
    from unnest(sessions) as s
$$;
select commit_routine_version('base', pg_temp.body('Leg day:lower', 'Run:run'), 'First');
select commit_routine_version('friends', pg_temp.body('Pickup:full_body'), 'First');

-- Any shape --------------------------------------------------------------------------

select lives_ok(
    $$select save_routine_schedule('base', '2026-12-28', '2027-01-03',
        '{"mon": [{"session": "Leg day"}], "wed": [{"session": "Run", "time": "am"}, {"session": "Run", "time": "pm"}]}')$$,
    'a weekly plan, two runs on one day'
);
select lives_ok(
    $$select save_routine_schedule('base', '2027-01-04', '2027-01-06',
        '{"days": [[{"session": "Leg day"}], [{"session": "Run"}], []]}', 'a 3-day block')$$,
    'an n-day cycle'
);
select lives_ok(
    $$select save_routine_schedule('base', '2027-01-07', '2027-01-31',
        '{"targets": [{"session": "Run", "times": 3}, {"session": "Leg day", "times": 1}], "mood": "loose"}')$$,
    'a checklist, with keys of its own'
);
select lives_ok(
    $$select save_routine_schedule('base', '2027-02-01', '2027-02-07', '{}')$$,
    'an empty plan'
);

-- Session names ----------------------------------------------------------------------

select throws_like(
    $$select save_routine_schedule('base', '2027-03-01', '2027-03-07', '{"mon": [{"session": "Leg"}, {"session": "Run"}]}')$$,
    'unknown sessions: {Leg} (the routine''s current sessions are {"Leg day",Run})',
    'a session must be in the routine, and the error lists the ones that are'
);
select throws_like(
    $$select save_routine_schedule('base', '2027-03-01', '2027-03-07', '{"mon": [{"session": 3}]}')$$,
    'every "session" in a plan must be a session name, as a string', 'a session is named by a string'
);
select throws_like(
    $$select save_routine_schedule('friends', '2027-03-01', '2027-03-07', '{"mon": [{"session": "Leg day"}]}')$$,
    'unknown sessions: {"Leg day"}%', 'each routine has its own sessions'
);
select throws_like(
    $$insert into routine_schedules (routine_id, starts_on, ends_on, plan)
      select id, '2027-03-01', '2027-03-07', '{"session": "Nope"}' from routines where slug = 'base'$$,
    'unknown sessions: {Nope}%', 'the check holds for a direct insert too'
);

-- Periods ----------------------------------------------------------------------------

select throws_like(
    $$select save_routine_schedule('base', '2027-01-02', '2027-01-05', '{}')$$,
    'overlaps the base schedule for 2026-12-28 to 2027-01-03', 'periods of one routine never overlap'
);
select throws_ok(
    $$insert into routine_schedules (routine_id, starts_on, ends_on, plan)
      select id, '2027-01-02', '2027-01-05', '{}' from routines where slug = 'base'$$,
    '23P01', null, 'not even written directly'
);
select lives_ok(
    $$select save_routine_schedule('friends', '2026-12-28', '2027-01-03', '{"sat": [{"session": "Pickup"}]}')$$,
    'another routine may cover the same days'
);
select throws_ok(
    $$select save_routine_schedule('base', '2027-03-07', '2027-03-01', '{}')$$,
    '23514', null, 'a period ends on or after its start'
);
select throws_ok(
    $$select save_routine_schedule('base', '2027-03-01', '2027-03-07', '[]')$$,
    '23514', null, 'a plan is an object'
);
select throws_like(
    $$select save_routine_schedule('nope', '2027-03-01', '2027-03-07', '{}')$$,
    'unknown routine nope', 'the routine must exist'
);

-- Saving again: edited in place ------------------------------------------------------

select is(
    (save_routine_schedule('base', '2026-12-28', '2027-01-03', '{"mon": [{"session": "Run"}]}', 'changed')).notes,
    'changed', 'the same start day replaces that period''s plan'
);
select results_eq(
    $$select count(*)::int, count(*) filter (where starts_on = '2026-12-28' and plan = '{"mon": [{"session": "Run"}]}')::int
      from routine_schedules as s inner join routines as r on r.id = s.routine_id where r.slug = 'base'$$,
    $$values (4, 1)$$, 'still one row for that period, with the new plan'
);

-- A new routine version --------------------------------------------------------------

select log_workout('{"performed_at": "2026-12-29T12:00Z", "routine": "base", "routine_session": "Leg day",
    "sets": [{"exercise": "squat", "set": 1, "reps": 5}]}');
select log_workout('{"performed_at": "2027-01-15T12:00Z", "routine": "base", "routine_session": "Run",
    "sets": [{"exercise": "squat", "set": 1, "reps": 5}]}');
-- Used, so this is version 2: Run dropped, Shoulder added.
select commit_routine_version('base', pg_temp.body('Leg day:lower', 'Shoulder:shoulder'), 'Shoulders');

select lives_ok(
    $$select save_routine_schedule('base', '2027-02-08', '2027-02-14', '{"tue": [{"session": "Shoulder"}]}')$$,
    'a session of the latest version can be planned'
);
select throws_like(
    $$select save_routine_schedule('base', '2027-02-15', '2027-02-21', '{"tue": [{"session": "Run"}]}')$$,
    'unknown sessions: {Run}%', 'one dropped from it cannot'
);
select lives_ok(
    $$update routine_schedules set notes = 'travel', ends_on = '2027-01-02' where starts_on = '2026-12-28'
      and routine_id = (select id from routines where slug = 'base')$$,
    'a past period keeps its old sessions when only its dates or notes change'
);
select throws_like(
    $$update routine_schedules set plan = plan || '{"note": "x"}' where starts_on = '2026-12-28'
      and routine_id = (select id from routines where slug = 'base')$$,
    'unknown sessions: {Run}%', 'a changed plan is checked against the current version'
);

-- Progress ---------------------------------------------------------------------------

select results_eq(
    $$select routine_slug, starts_on, jsonb_path_query_array(done, '$[*].session'), jsonb_path_query_array(done, '$[*].date')
      from routine_schedule_progress where routine_slug = 'base' and starts_on in ('2026-12-28', '2027-01-07') order by starts_on$$,
    $$values ('base', '2026-12-28'::date, '["Leg day"]'::jsonb, '["2026-12-29"]'::jsonb),
             ('base', '2027-01-07'::date, '["Run"]'::jsonb, '["2027-01-15"]'::jsonb)$$,
    'each period shows the routine''s workouts done in it, from any version'
);
select is(
    (select done from routine_schedule_progress where routine_slug = 'friends'), '[]'::jsonb,
    'another routine''s workouts are not counted'
);

-- Other users ------------------------------------------------------------------------

select set_config('test.base_id', (select id::text from routines where slug = 'base'), true);
set local role authenticated;
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-00000000000b", "role": "authenticated"}';

select results_eq(
    $$select (select count(*) from routine_schedules)::int, (select count(*) from routine_schedule_progress)::int$$,
    $$values (0, 0)$$, 'another user sees no schedules'
);
select throws_ok(
    $$insert into routine_schedules (routine_id, starts_on, ends_on, plan)
      values (current_setting('test.base_id')::bigint, '2027-05-01', '2027-05-07', '{}')$$,
    '23503', null, 'nor can they schedule a routine they do not own'
);

reset role;
select * from finish();
rollback;
