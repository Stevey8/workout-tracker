"""The database, reached as the signed-in user: row level security applies to
everything here, as it would to an app. No service role key, ever."""

import os
from collections import Counter, defaultdict

from supabase import create_client


class Database:
    def __init__(self) -> None:
        missing = [k for k in ("SUPABASE_URL", "SUPABASE_KEY", "SUPABASE_EMAIL", "SUPABASE_PASSWORD") if not os.getenv(k)]
        if missing:
            raise SystemExit(f"Set {', '.join(missing)} in .env (see .env.example)")
        self.client = create_client(os.environ["SUPABASE_URL"], os.environ["SUPABASE_KEY"])
        self.client.auth.sign_in_with_password(
            {"email": os.environ["SUPABASE_EMAIL"], "password": os.environ["SUPABASE_PASSWORD"]}
        )

    def library(self) -> list[dict]:
        """Every exercise the user can log: the starters and their own, with their own notes."""
        columns = "slug, name, is_starter, log_format, laterality, is_composite, description, my_notes"
        rows = self.client.table("exercise_library").select(columns).order("slug").execute().data
        return [{k: v for k, v in row.items() if v is not None} for row in rows]

    def load_types(self) -> list[str]:
        return [r["id"] for r in self.client.table("ref_load_types").select("id").order("id").execute().data]

    def session_types(self) -> list[dict]:
        """Session types the user can pick: the starters and their own."""
        rows = self.client.table("ref_session_types").select("slug, name, category")
        return rows.eq("is_archived", False).order("sort_order").order("slug").execute().data

    def time_zone(self) -> str | None:
        """The time zone in the user's profile, if they set one."""
        found = self.client.table("profiles").select("time_zone").limit(1).execute().data
        return found[0]["time_zone"] if found else None

    def routine(self) -> dict:
        """The routine in use (the one used last, else the newest): its slug, current version,
        and each session's type and exercise slugs in order."""
        routines = self.client.table("current_routines").select("slug, name, version_no, started_on, last_used_on")
        found = routines.order("last_used_on", desc=True, nullsfirst=False).order("committed_at", desc=True)
        found = found.limit(1).execute().data
        if not found:
            return {"slug": None, "sessions": {}}
        rows = self.client.table("current_routine_exercises").select("session_name, session_type, exercise_slug, position")
        rows = rows.eq("routine_slug", found[0]["slug"]).order("session_name").order("position")
        sessions: dict[str, dict] = {}
        for row in rows.execute().data:
            session = sessions.setdefault(row["session_name"], {"type": row["session_type"], "exercises": []})
            session["exercises"].append(row["exercise_slug"])
        return {**found[0], "sessions": sessions}

    def usual_session_types(self) -> dict[str, str]:
        """The session type each exercise was most often logged under: a hint for typing a new workout."""
        rows = self.client.table("set_log").select("exercise_slug, session_type, workout_session_id").execute().data
        counts: dict[str, Counter] = defaultdict(Counter)
        for row in {(r["exercise_slug"], r["session_type"], r["workout_session_id"]) for r in rows}:
            counts[row[0]][row[1]] += 1
        return {slug: c.most_common(1)[0][0] for slug, c in counts.items()}

    def log_workout(self, workout: dict, overwrite: bool = False) -> dict:
        return self.client.rpc("log_workout", {"workout": workout, "overwrite": overwrite}).execute().data

    def history(self, exercise: str | None = None, session: str | None = None, workouts: int = 3) -> list[dict]:
        """The latest workouts that match, newest first, with their sets.

        session: a routine session name or a session type slug.
        """
        found = self.client.table("set_log").select("workout_session_id, session_date, performed_at")
        if exercise:
            found = found.eq("exercise_slug", exercise)
        if session:
            found = found.or_(f'session_type.eq."{session}",routine_session.eq."{session}"')
        found = found.order("session_date", desc=True).order("performed_at", desc=True).execute().data
        ids = list(dict.fromkeys(r["workout_session_id"] for r in found))[:workouts]
        if not ids:
            return []
        columns = (
            "workout_session_id, session_date, performed_at, session_type, routine_slug, routine_session, exercise_slug, "
            "set_number, set_type, side, reps, duration_s, distance_m, load_lb, load_type, actual_rpe, notes"
        )
        sets = self.client.table("set_log").select(columns).in_("workout_session_id", ids)
        if exercise:
            sets = sets.eq("exercise_slug", exercise)
        heads: dict[int, dict] = {}
        by_workout = defaultdict(list)
        head_keys = ("session_date", "performed_at", "session_type", "routine_slug", "routine_session")
        for row in sets.order("set_id").execute().data:
            key = row.pop("workout_session_id")
            heads.setdefault(key, {k: row[k] for k in head_keys})
            by_workout[key].append({k: v for k, v in row.items() if v is not None and k not in head_keys})
        notes = self.client.table("workout_sessions").select("id, notes").in_("id", ids).execute().data
        notes = {r["id"]: r["notes"] for r in notes}
        return [
            {"id": key, **{k: v for k, v in heads[key].items() if v is not None},
             **({"notes": notes[key]} if notes.get(key) else {}), "sets": by_workout[key]}
            for key in ids
        ]
