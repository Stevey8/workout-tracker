-- Plan "base": every session of the plan, by exercise slug, in order.
--
-- Declarative and safe to rerun. Each run compares these sessions with the
-- current version of the plan:
--   - the same: nothing happens
--   - different: a new version is committed with change_note below
-- To change the plan, edit the sessions (and change_note) and run it again.
-- Every session belongs here: a version holds the whole plan, so a session left
-- out of this file is left out of the new version. Load the library first.
--
--   npx supabase db query [--remote] -f supabase/scripts/plans/base.sql
do $$
declare
    plan_slug constant text := 'base';
    plan_name constant text := 'Base';
    change_note constant text := 'Leg day';
    sessions constant jsonb := '{
        "leg": [
            "squat",
            "single_leg_rdl",
            "seated_leg_curl_single_leg_eccentric",
            "bulgarian_split_squat",
            "lateral_lunge"
        ]
    }';
    unknown text[];
    new_body jsonb;
    result public.plan_versions;
begin
    select array_agg(distinct x.slug) into unknown
    from jsonb_each(sessions) as s, jsonb_array_elements_text(s.value) as x (slug)
    where not exists (select 1 from public.exercises as e where e.slug = x.slug);
    if unknown is not null then
        raise exception 'not in the exercise library: %', unknown;
    end if;

    -- Slugs to ids, keeping each session's order.
    select jsonb_build_object('sessions', jsonb_object_agg(s.key, jsonb_build_object(
        'exercise_ids',
        (select jsonb_agg(e.id order by x.position)
         from jsonb_array_elements_text(s.value) with ordinality as x (slug, position)
         inner join public.exercises as e on e.slug = x.slug)
    )))
    into new_body
    from jsonb_each(sessions) as s;

    insert into public.plans (slug, name) values (plan_slug, plan_name)
    on conflict (slug) do update set name = excluded.name
    where plans.name is distinct from excluded.name;

    if new_body is distinct from (select c.body from public.current_plans as c where c.slug = plan_slug) then
        result := public.commit_plan_version(plan_slug, new_body, change_note);
        raise notice 'committed % version %', plan_slug, result.version;
    else
        raise notice '% is unchanged, no new version', plan_slug;
    end if;
end;
$$;
