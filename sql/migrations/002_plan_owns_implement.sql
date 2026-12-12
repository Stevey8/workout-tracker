-- The catalog is descriptive only: implement and load basis come from the plan
-- and are stored on each set. sets.implement_id null means no implement.
alter table exercises
    drop column load_basis,
    drop column default_implement;

-- With unit bw, load is a signed offset from bodyweight.
alter table sets
    drop constraint sets_load_check,
    add constraint sets_load_check check (load >= 0 or unit is not distinct from 'bw');
