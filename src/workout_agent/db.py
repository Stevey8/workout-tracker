"""The database, reached as the signed-in user: row level security applies to
everything here, as it would to an app. No service role key, ever."""

import os
from collections import defaultdict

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
        columns = "slug, name, log_format, laterality, description"
        return self.client.table("exercises").select(columns).order("slug").execute().data

    def load_types(self) -> list[str]:
        return [r["id"] for r in self.client.table("ref_load_types").select("id").order("id").execute().data]

    def plan(self) -> dict:
        """The plan being followed: slug, started_on, and each session's exercise slugs in order."""
        plans = self.client.table("current_plans").select("slug, name, version, started_on")
        found = plans.order("started_on", desc=True, nullsfirst=False).limit(1).execute().data
        if not found:
            return {"slug": None, "started_on": None, "sessions": {}}
        rows = self.client.table("current_plan_exercises").select("session_key, exercise_slug, position")
        rows = rows.eq("plan_slug", found[0]["slug"]).order("session_key").order("position")
        sessions = defaultdict(list)
        for row in rows.execute().data:
            sessions[row["session_key"]].append(row["exercise_slug"])
        return {**found[0], "sessions": dict(sessions)}

    def log_workout(self, workout: dict, overwrite: bool = False) -> dict:
        return self.client.rpc("log_workout", {"workout": workout, "overwrite": overwrite}).execute().data

    def history(self, exercise: str | None = None, session: str | None = None, workouts: int = 3) -> list[dict]:
        """The latest workouts that match, newest first, with their sets."""
        found = self.client.table("set_log").select("workout_id, performed_at")
        columns = "workout_id, exercise_slug, set_number, side, reps, duration_s, distance_m, load_lb, load_type, notes"
        if exercise:
            found = found.eq("exercise_slug", exercise)
        if session:
            found = found.eq("session_key", session)
        ids = list(dict.fromkeys(r["workout_id"] for r in found.order("performed_at", desc=True).execute().data))[:workouts]
        if not ids:
            return []
        heads = self.client.table("workouts").select("id, performed_at, session_key, notes").in_("id", ids)
        sets = self.client.table("set_log").select(columns).in_("workout_id", ids)
        if exercise:
            sets = sets.eq("exercise_slug", exercise)
        by_workout = defaultdict(list)
        for row in sets.order("set_id").execute().data:
            by_workout[row.pop("workout_id")].append({k: v for k, v in row.items() if v is not None})
        result = heads.order("performed_at", desc=True).execute().data
        return [{**w, "sets": by_workout[w["id"]]} for w in result]
