-- Plan "example": every session of the plan, by exercise slug, in order.
--
-- Declarative and safe to rerun. Each run compares these sessions with the
-- current version of the plan:
--   - the same: nothing happens
--   - different: a new version is committed with change_note below
-- To change the plan, edit the sessions (and change_note) and run it again.
-- Every session belongs here: a version holds the whole plan, so a session left
-- out of this file is left out of the new version. Load the library first.
-- The plan belongs to the user whose email is owner_email.
--
--   npx supabase db query [--remote] -f supabase/examples/plans/example.sql
do $$
declare
    owner_email constant text := 'demo@example.com';
    plan_slug constant text := 'example';
    plan_name constant text := 'Example';
    started_on constant date := '2026-12-14';  -- first day it was followed, or null
    change_note constant text := 'Lower and upper';
    sessions constant jsonb := '{
        "lower": ["back_squat", "romanian_deadlift", "split_squat", "farmers_walk"],
        "upper": ["bench_press", "pull_up", "dead_bug", "side_plank"],
        "conditioning": ["row_erg"]
    }';
    owner uuid := public.owner_id_for(owner_email);
    unknown text[];
    new_body jsonb;
    result public.plan_versions;
begin
    select array_agg(distinct x.slug) into unknown
    from jsonb_each(sessions) as s, jsonb_array_elements_text(s.value) as x (slug)
    where not exists (select 1 from public.exercises as e where e.slug = x.slug and e.owner_id = owner);
    if unknown is not null then
        raise exception 'not in the exercise library: %', unknown;
    end if;

    -- Slugs to ids, keeping each session's order.
    select jsonb_build_object('sessions', jsonb_object_agg(s.key, jsonb_build_object(
        'exercise_ids',
        (select jsonb_agg(e.id order by x.position)
         from jsonb_array_elements_text(s.value) with ordinality as x (slug, position)
         inner join public.exercises as e on e.slug = x.slug and e.owner_id = owner)
    )))
    into new_body
    from jsonb_each(sessions) as s;

    insert into public.plans (owner_id, slug, name, started_on) values (owner, plan_slug, plan_name, started_on)
    on conflict (owner_id, slug) do update set name = excluded.name, started_on = excluded.started_on
    where (plans.name, plans.started_on) is distinct from (excluded.name, excluded.started_on);

    if new_body is distinct from (select c.body from public.current_plans as c where c.slug = plan_slug and c.owner_id = owner) then
        result := public.commit_plan_version(plan_slug, new_body, change_note, owner);
        raise notice 'committed % version %', plan_slug, result.version;
    else
        raise notice '% is unchanged, no new version', plan_slug;
    end if;
end;
$$;
