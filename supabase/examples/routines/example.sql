-- Routine "example": every session of the routine, its session type, and its
-- exercises by slug, in order.
--
-- Declarative and safe to rerun. Each run compares these sessions with the
-- current version of the routine:
--   - the same: nothing happens
--   - different: commit_routine_version saves them. It edits the current version
--     in place while no workout follows it yet, and commits a new version (with
--     change_note below) once one does, so past workouts keep what they followed.
-- Every session belongs here: a version holds the whole routine, so a session
-- left out of this file is left out of the version. Load the library first.
--
-- Each session has a type, a slug from ref_session_types: a starter (lower,
-- upper, core, run, ...) or one of the user's own, added below. A session named
-- like its type can leave the type out. When a routine starts and when it was
-- last used are not set here: they come from the workouts that follow it.
-- The routine belongs to the user whose email is user_email.
--
--   npx supabase db query [--remote] -f supabase/examples/routines/example.sql
do $$
declare
    user_email constant text := 'demo@example.com';
    routine_slug constant text := 'example';
    routine_name constant text := 'Example';
    change_note constant text := 'Lower, upper and conditioning';
    sessions constant jsonb := '{
        "lower": {"exercises": ["back_squat", "romanian_deadlift", "split_squat", "farmers_walk"]},
        "upper": {"exercises": ["bench_press", "pull_up", "dead_bug", "side_plank"]},
        "conditioning": {"type": "row", "exercises": ["row_erg"]}
    }';
    person uuid := public.user_id_for(user_email);
    unknown text[];
    new_body jsonb;
    result public.routine_versions;
begin
    -- A session type of the user's own: no starter type fits rowing.
    insert into public.ref_session_types (user_id, slug, name, category)
    values (person, 'row', 'Row', 'cardio')
    on conflict (user_id, slug) do nothing;

    -- Starters (user_id null) and the user's own exercises.
    select array_agg(distinct x.slug) into unknown
    from jsonb_each(sessions) as s, jsonb_array_elements_text(s.value -> 'exercises') as x (slug)
    where not exists (
        select 1 from public.exercises as e
        where e.slug = x.slug and (e.user_id = person or e.user_id is null));
    if unknown is not null then
        raise exception 'not in the exercise library: %', unknown;
    end if;

    -- Slugs to ids, keeping each session's order; the type only when it differs from the name.
    select jsonb_build_object('sessions', jsonb_object_agg(s.key,
        jsonb_build_object('exercise_ids', coalesce(
            (select jsonb_agg(e.id order by x.position)
             from jsonb_array_elements_text(s.value -> 'exercises') with ordinality as x (slug, position)
             inner join public.exercises as e on e.slug = x.slug and (e.user_id = person or e.user_id is null)),
            '[]'::jsonb))
        || case when s.value ->> 'type' <> s.key then jsonb_build_object('type', s.value ->> 'type') else '{}'::jsonb end
    ))
    into new_body
    from jsonb_each(sessions) as s;

    insert into public.routines (user_id, slug, name) values (person, routine_slug, routine_name)
    on conflict (user_id, slug) do update set name = excluded.name
    where routines.name is distinct from excluded.name;

    if new_body is distinct from (
        select c.body from public.current_routines as c where c.slug = routine_slug and c.user_id = person
    ) then
        result := public.commit_routine_version(routine_slug, new_body, change_note, person);
        raise notice 'saved % version %', routine_slug, result.version_no;
    else
        raise notice '% is unchanged', routine_slug;
    end if;
end;
$$;
