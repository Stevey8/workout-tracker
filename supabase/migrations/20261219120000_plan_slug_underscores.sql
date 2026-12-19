-- Slugs use one rule everywhere: lowercase letters, digits and _, no -.
-- Exercise slugs and session keys already follow it; plan slugs allowed - too.

alter table public.plans drop constraint plans_slug_check;
alter table public.plans add constraint plans_slug_check check (slug ~ '^[a-z0-9_]+$');
