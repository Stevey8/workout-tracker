-- Step 8 of 11: row level security.
--
-- Every user-owned row has user_id: using and with check on
-- user_id = (select auth.uid()). Composite (parent_id, user_id) keys already stop a
-- row from hanging under another user's row. What is left for with check: every
-- exercise or session type a row points at must be a starter or the user's own.
-- Starters (user_id null) are readable by every signed-in user and writable by none.

alter table public.profiles enable row level security;
alter table public.exercise_notes enable row level security;
alter table public.routine_sessions enable row level security;
alter table public.routine_exercises enable row level security;
alter table public.slot_assignments enable row level security;
alter table public.programs enable row level security;
alter table public.cycles enable row level security;
alter table public.prescriptions enable row level security;
alter table public.rep_max_records enable row level security;

-- ------------------------------------------------ helpers
-- Run with the caller's rights, so RLS on the tables they read applies as well.

create function public.can_use_exercise(exercise bigint) returns boolean
language sql stable set search_path = '' as $$
    select exists (
        select 1 from public.exercises as e
        where e.id = exercise and (e.user_id is null or e.user_id = (select auth.uid()))
    );
$$;

create function public.can_use_session_type(type_id bigint) returns boolean
language sql stable set search_path = '' as $$
    select exists (
        select 1 from public.ref_session_types as t
        where t.id = type_id and (t.user_id is null or t.user_id = (select auth.uid()))
    );
$$;

revoke execute on function public.can_use_exercise(bigint), public.can_use_session_type(bigint)
from public, anon;
grant execute on function public.can_use_exercise(bigint), public.can_use_session_type(bigint)
to authenticated;

-- ------------------------------------------------ starters and own rows

create policy "read starters and own" on public.ref_session_types for select to authenticated
    using (user_id is null or user_id = (select auth.uid()));
create policy "owners insert" on public.ref_session_types for insert to authenticated
    with check (user_id = (select auth.uid()));
create policy "owners update" on public.ref_session_types for update to authenticated
    using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy "owners delete" on public.ref_session_types for delete to authenticated
    using (user_id = (select auth.uid()));

drop policy "owners only" on public.exercises;
create policy "read starters and own" on public.exercises for select to authenticated
    using (user_id is null or user_id = (select auth.uid()));
create policy "owners insert" on public.exercises for insert to authenticated
    with check (user_id = (select auth.uid()));
create policy "owners update" on public.exercises for update to authenticated
    using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy "owners delete" on public.exercises for delete to authenticated
    using (user_id = (select auth.uid()));

drop policy "owners only" on public.exercise_relationships;
create policy "read starters and own" on public.exercise_relationships for select to authenticated
    using (user_id is null or user_id = (select auth.uid()));
create policy "owners insert" on public.exercise_relationships for insert to authenticated
    with check (
        user_id = (select auth.uid())
        and public.can_use_exercise(from_exercise_id) and public.can_use_exercise(to_exercise_id)
    );
create policy "owners update" on public.exercise_relationships for update to authenticated
    using (user_id = (select auth.uid()))
    with check (
        user_id = (select auth.uid())
        and public.can_use_exercise(from_exercise_id) and public.can_use_exercise(to_exercise_id)
    );
create policy "owners delete" on public.exercise_relationships for delete to authenticated
    using (user_id = (select auth.uid()));

-- ------------------------------------------------ own rows only

create policy "owners only" on public.profiles for all to authenticated
    using (id = (select auth.uid())) with check (id = (select auth.uid()));

create policy "owners only" on public.exercise_notes for all to authenticated
    using (user_id = (select auth.uid()))
    with check (user_id = (select auth.uid()) and public.can_use_exercise(exercise_id));

create policy "owners only" on public.programs for all to authenticated
    using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy "owners only" on public.cycles for all to authenticated
    using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy "owners only" on public.prescriptions for all to authenticated
    using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

create policy "owners only" on public.rep_max_records for all to authenticated
    using (user_id = (select auth.uid()))
    with check (user_id = (select auth.uid()) and public.can_use_exercise(exercise_id));

create policy "owners only" on public.routine_sessions for all to authenticated
    using (user_id = (select auth.uid()))
    with check (user_id = (select auth.uid()) and public.can_use_session_type(session_type_id));

create policy "owners only" on public.routine_exercises for all to authenticated
    using (user_id = (select auth.uid()))
    with check (user_id = (select auth.uid()) and public.can_use_exercise(exercise_id));

create policy "owners only" on public.slot_assignments for all to authenticated
    using (user_id = (select auth.uid()))
    with check (user_id = (select auth.uid()) and public.can_use_exercise(exercise_id));

-- Existing policies, now with the new links checked too.
drop policy "owners only" on public.workout_sessions;
create policy "owners only" on public.workout_sessions for all to authenticated
    using (user_id = (select auth.uid()))
    with check (user_id = (select auth.uid()) and public.can_use_session_type(session_type_id));

drop policy "owners only" on public.sets;
create policy "owners only" on public.sets for all to authenticated
    using (user_id = (select auth.uid()))
    with check (user_id = (select auth.uid()) and public.can_use_exercise(exercise_id));
