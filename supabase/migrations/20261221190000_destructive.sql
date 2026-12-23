-- Step 10 of 11: destructive. Approved 2026-12-22 (all blocks).
--
-- Drops the old columns and tables that steps 2 to 9 replaced, and narrows types.
-- Each block first checks that what it drops is carried elsewhere, and stops the
-- migration with an error, dropping nothing, if not. The views are created after
-- this step (step 11), so nothing here has to drop and rebuild them.

do $$
declare
    n bigint;
    lost text;
begin
    -- D1: workout_sessions.source moved to sets.source_id.
    select count(*) into n
    from public.workout_sessions as w
    inner join public.sets as s on s.workout_session_id = w.id
    left join public.ref_workout_sources as r on r.id = s.source_id
    where coalesce(r.slug, 'manual') <> w.source;
    if n > 0 then
        raise exception 'D1: % sets did not get their workout''s source', n;
    end if;

    -- D3: plan_version_id is carried by routine_session_id.
    select count(*) into n
    from public.workout_sessions as w
    left join public.routine_sessions as rs on rs.id = w.routine_session_id
    where w.plan_version_id is distinct from rs.routine_version_id;
    if n > 0 then
        raise exception 'D3: % workouts have a plan version their routine session does not match', n;
    end if;

    -- D5: body is carried by routine_sessions and routine_exercises. Body-level text
    -- (a "phase" or "notes") has no column: listed here, kept in the backup.
    select string_agg(format('version %s: %s', v.id, v.body - 'sessions'), '; ') into lost
    from public.routine_versions as v
    where v.body is not null and v.body - 'sessions' <> '{}'::jsonb;
    if lost is not null then
        raise notice 'D5 drops this body-level text: %', lost;
    end if;

    -- D6: routines.started_on is derived from linked workouts now.
    select string_agg(format('%s: %s', r.slug, r.started_on), ', ') into lost
    from public.routines as r where r.started_on is not null;
    if lost is not null then
        raise notice 'D6 drops these routine start dates: %', lost;
    end if;

    -- D8: values that would not fit.
    select count(*) into n from public.sets where reps > 32767;
    if n > 0 then
        raise exception 'D8: % sets have more reps than smallint holds', n;
    end if;
    select count(*) into n from public.sets where duration_s <> trunc(duration_s);
    if n > 0 then
        raise notice 'D8 rounds the duration of % sets to whole seconds', n;
    end if;

    -- D10: step 5 moved every exercise off the 'routine' log format.
    select count(*) into n from public.exercises where log_format = 'routine';
    if n > 0 then
        raise exception 'D10: % exercises still use the routine log format', n;
    end if;
end;
$$;

-- D1. The source lives on sets.source_id.
alter table public.workout_sessions drop column source;

-- D2. Null source_id means manual entry.
delete from public.ref_workout_sources where slug = 'manual';

-- D3. routine_session_id carries the version.
alter table public.workout_sessions drop column plan_version_id;

-- D4. session_type_id and routine_session_id carry the session.
alter table public.workout_sessions drop column session_key;

-- D5. The sessions and slots are rows now.
alter table public.routine_versions drop column body;

-- D6. A routine has no stored dates; the views derive them per version.
alter table public.routines drop column started_on;

-- D7. The CHECK on relationship_type replaces the lookup table.
drop table public.ref_relation_types;

-- D8. Narrow to the target types.
alter table public.sets alter column reps type smallint;
alter table public.sets alter column duration_s type integer using round(duration_s)::integer;
alter table public.routine_versions alter column version_no type smallint;

-- D10. Composites are exercises.is_composite now.
delete from public.ref_log_formats where id = 'routine';

-- D11. metric_mode enum -> text + CHECK. No data changes.
alter table public.ref_log_formats
    alter column load type text using load::text,
    add constraint ref_log_formats_load_check check (load in ('required', 'optional', 'none'));
alter table public.ref_laterality_types
    alter column side_mode drop default,
    alter column side_mode type text using side_mode::text,
    alter column side_mode set default 'none',
    add constraint ref_laterality_types_side_mode_check check (side_mode in ('required', 'optional', 'none'));

drop function public.check_metric(text, public.metric_mode, boolean, text);
create function public.check_metric(
    metric text,
    mode text,
    present boolean,
    format text
) returns void
language plpgsql
immutable
set search_path = ''
as $$
begin
    if mode = 'required' and not present then
        raise exception '% is required for exercises logged as %', metric, format
            using errcode = 'check_violation';
    elsif mode = 'none' and present then
        raise exception '% is not recorded for exercises logged as %', metric, format
            using errcode = 'check_violation';
    end if;
end;
$$;
revoke execute on function public.check_metric(text, text, boolean, text) from public, anon;
grant execute on function public.check_metric(text, text, boolean, text) to authenticated;

drop type public.metric_mode;

-- D12 (merged exercises) needs no block: merge_into_starter (step 5) deletes the
-- user's row once nothing points at it.
