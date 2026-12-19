-- A weight nobody wrote down should not keep a workout out of the log. Any load type
-- may now leave load_lb null, as band always could: the set was loaded, and how
-- heavy is not known. The load type itself is still required where it was.
--
-- Asking for the weight is the job of whoever logs, before calling the database.
-- load_lb_optional stays as the switch: set it to false to insist for one load type.
alter table public.ref_load_types alter column load_lb_optional set default true;
update public.ref_load_types set load_lb_optional = true;

comment on column public.ref_load_types.load_lb_optional is
    'A set of this type may leave load_lb null: the weight is not known.';
