-- Closest exercises to a name that is not in the library. Matches on spelling
-- (trigrams), not meaning: it catches typos and wording, not abbreviations such as
-- "rdl". Suggestions only, the caller decides: a high score is no proof of a match.

create extension if not exists pg_trgm with schema extensions;

-- for_owner is the signed-in user; scripts run as the database owner pass it.
-- It runs with the caller's rights, so a user only ever sees their own exercises.
create function public.suggest_exercises(
    typed text,
    for_owner uuid default auth.uid(),
    max_results integer default 3
) returns table (slug text, name text, score real)
language sql
stable
set search_path = ''
as $$
    select e.slug, e.name, m.score
    from public.exercises as e
    cross join lateral (
        select greatest(
            extensions.similarity(replace(typed, '_', ' '), replace(e.slug, '_', ' ')),
            extensions.word_similarity(replace(typed, '_', ' '), e.name)
        ) as score
    ) as m
    where e.owner_id = for_owner
    order by m.score desc, e.slug
    limit max_results;
$$;

revoke execute on function public.suggest_exercises(text, uuid, integer) from public, anon;
grant execute on function public.suggest_exercises(text, uuid, integer) to authenticated;
