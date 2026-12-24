-- Schedules for routine "example": when its sessions are planned, period by period.
--
-- A plan is JSON of any shape. These three periods show three ways to plan, but
-- they are only examples: name each session as {"session": "<name>"}, with a session
-- name of the routine's current version, and shape the rest however you like.
--   - a week with fixed days, more than one session on a day, an optional time
--   - a 3-day cycle, repeated
--   - a checklist: how many times each session, any day
--
-- Safe to rerun: a period whose plan and dates are already saved is left alone.
-- Saving another plan for the same start day replaces that period. Periods of one
-- routine never overlap. Load the routine example first.
--
--   npx supabase db query [--remote] -f supabase/examples/schedules/example.sql
do $$
declare
    user_email constant text := 'demo@example.com';
    routine_slug constant text := 'example';
    periods constant jsonb := '[
        {"starts_on": "2026-12-28", "ends_on": "2027-01-03", "plan": {
            "mon": [{"session": "lower"}],
            "tue": [{"session": "upper"}],
            "wed": [{"session": "conditioning", "time": "am"}, {"session": "conditioning", "time": "pm"}],
            "thu": [{"session": "lower"}],
            "fri": [{"session": "upper"}]
        }},
        {"starts_on": "2027-01-04", "ends_on": "2027-01-09", "notes": "Travel: 3-day blocks", "plan": {
            "days": [[{"session": "lower"}], [{"session": "upper"}], [{"session": "conditioning"}]],
            "repeat": true
        }},
        {"starts_on": "2027-01-10", "ends_on": "2027-01-16", "plan": {
            "targets": [{"session": "lower", "times": 2}, {"session": "upper", "times": 2},
                        {"session": "conditioning", "times": 3}]
        }}
    ]';
    person uuid := public.user_id_for(user_email);
    period jsonb;
begin
    for period in select p from jsonb_array_elements(periods) as p loop
        if exists (
            select 1 from public.routine_schedules as s
            inner join public.routines as r on r.id = s.routine_id
            where r.slug = routine_slug and r.user_id = person
                and s.starts_on = (period ->> 'starts_on')::date
                and s.ends_on = (period ->> 'ends_on')::date
                and s.plan = period -> 'plan'
                and s.notes is not distinct from period ->> 'notes'
        ) then
            raise notice '% from % is unchanged', routine_slug, period ->> 'starts_on';
        else
            perform public.save_routine_schedule(routine_slug, (period ->> 'starts_on')::date,
                (period ->> 'ends_on')::date, period -> 'plan', period ->> 'notes', person);
            raise notice 'saved % from %', routine_slug, period ->> 'starts_on';
        end if;
    end loop;
end;
$$;
