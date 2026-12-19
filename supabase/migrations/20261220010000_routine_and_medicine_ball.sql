-- Reference data for two cases the first logs brought up.

-- A fixed routine done as one thing, such as a set of wrist movements in several
-- positions. Its parts are in the exercise's description, not in the log. A part
-- that needs tracking of its own becomes its own exercise.
insert into public.ref_log_formats (id, name, reps_mode, duration_mode, distance_mode, load_mode)
values ('routine', 'Routine, reps are rounds', 'required', 'none', 'none', 'optional');

insert into public.ref_load_types (id, description) values ('medicine_ball', null);
