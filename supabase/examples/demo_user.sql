-- A demo user for the examples, in the LOCAL database only. Safe to rerun.
-- On a hosted project, create users in the dashboard (Authentication > Users)
-- instead: this row has no password, so it cannot sign in.
--
--   npx supabase db query -f supabase/examples/demo_user.sql
insert into auth.users (id, email)
values ('00000000-0000-0000-0000-00000000d3e0', 'demo@example.com')
on conflict (id) do nothing;
