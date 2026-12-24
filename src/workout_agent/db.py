"""The database, reached as the signed-in user: row level security applies to
everything here, as it would to an app. No service role key, ever."""

import os
import re
from collections import Counter, defaultdict

from supabase import create_client


def in_last_order(exercises: list[str], last: list[str]) -> list[str]:
    """A routine session's exercises, which have no order of their own, for reading: those done in
    its latest workout in the order done there, then the rest alphabetically. Exercises done then
    but no longer in the session are left out."""
    done = [slug for slug in last if slug in exercises]
    return done + sorted(slug for slug in exercises if slug not in done)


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
        and each session's type and exercise slugs, in the order last done (see in_last_order)."""
        routines = self.client.table("current_routines").select("slug, name, version_no, started_on, last_used_on")
        found = routines.order("last_used_on", desc=True, nullsfirst=False).order("committed_at", desc=True)
        found = found.limit(1).execute().data
        if not found:
            return {"slug": None, "sessions": {}}
        rows = self.client.table("current_routine_exercises").select("session_name, session_type, exercise_slug")
        rows = rows.eq("routine_slug", found[0]["slug"]).order("session_name").order("exercise_slug")
        sessions: dict[str, dict] = {}
        for row in rows.execute().data:
            session = sessions.setdefault(row["session_name"], {"type": row["session_type"], "exercises": []})
            session["exercises"].append(row["exercise_slug"])
        last = self.last_orders(found[0]["slug"])
        for name, session in sessions.items():
            session["exercises"] = in_last_order(session["exercises"], last.get(name, []))
        return {**found[0], "sessions": sessions}

    def last_orders(self, routine_slug: str) -> dict[str, list[str]]:
        """For each session of the routine, its exercises in the order of its latest workout."""
        rows = self.client.table("set_log").select("routine_session, workout_session_id, exercise_slug")
        rows = rows.eq("routine_slug", routine_slug).order("session_date", desc=True)
        rows = rows.order("performed_at", desc=True, nullsfirst=False).order("workout_session_id", desc=True)
        latest: dict[str, int] = {}
        order: dict[str, list[str]] = defaultdict(list)
        for row in rows.order("set_id").limit(2000).execute().data:
            name = row["routine_session"]
            if latest.setdefault(name, row["workout_session_id"]) == row["workout_session_id"]:
                if row["exercise_slug"] not in order[name]:
                    order[name].append(row["exercise_slug"])
        return order

    def schedules(self, day: str) -> list[dict]:
        """For each routine: its current sessions, and its schedule for the period around this day
        (or, if none covers it, the latest one before it) with the workouts done in that period."""
        sessions: dict[str, list[str]] = defaultdict(list)
        rows = self.client.table("current_routine_sessions").select("routine_slug, session_name")
        for row in rows.order("routine_slug").order("session_name").execute().data:
            sessions[row["routine_slug"]].append(row["session_name"])
        columns = "routine_slug, routine_name, starts_on, ends_on, plan, notes, done"
        rows = self.client.table("routine_schedule_progress").select(columns).lte("starts_on", day)
        latest: dict[str, dict] = {}
        for row in rows.order("starts_on", desc=True).limit(200).execute().data:
            latest.setdefault(row["routine_slug"], row)
        found = []
        for slug in sorted(set(sessions) | set(latest)):
            schedule = latest.get(slug)
            entry: dict = {"routine": slug, "sessions": sessions.get(slug, [])}
            if schedule:
                period = "current" if schedule["ends_on"] >= day else "previous"
                entry[period] = {k: v for k, v in schedule.items() if k != "routine_slug" and v is not None}
            found.append(entry)
        return found

    def save_schedule(self, routine: str, starts_on: str, ends_on: str, plan: dict, notes: str | None) -> dict:
        args = {"routine_slug": routine, "starts_on": starts_on, "ends_on": ends_on, "plan": plan, "notes": notes}
        return self.client.rpc("save_routine_schedule", args).execute().data

    def usual_session_types(self) -> dict[str, str]:
        """The session type each exercise was most often logged under: a hint for typing a new workout."""
        rows = self.client.table("set_log").select("exercise_slug, session_type, workout_session_id").execute().data
        counts: dict[str, Counter] = defaultdict(Counter)
        for row in {(r["exercise_slug"], r["session_type"], r["workout_session_id"]) for r in rows}:
            counts[row[0]][row[1]] += 1
        return {slug: c.most_common(1)[0][0] for slug, c in counts.items()}

    def same_day_workouts(self, key: str) -> list[dict]:
        """Workouts saved under this key, or under it with -2, -3, ...: the same kind on the same day.

        Each with its key, start time and exercises, oldest key first.
        """
        rows = self.client.table("workout_sessions").select("id, external_id, performed_at")
        rows = rows.like("external_id", f"{key}%").execute().data  # _ in a key is a wildcard: filtered below
        rows = [r for r in rows if re.fullmatch(re.escape(key) + r"(-\d+)?", r["external_id"])]
        if not rows:
            return []
        sets = self.client.table("set_log").select("workout_session_id, exercise_slug")
        sets = sets.in_("workout_session_id", [r["id"] for r in rows]).order("set_id").execute().data
        exercises = defaultdict(list)
        for s in sets:
            if s["exercise_slug"] not in exercises[s["workout_session_id"]]:
                exercises[s["workout_session_id"]].append(s["exercise_slug"])
        rows.sort(key=lambda r: (len(r["external_id"]), r["external_id"]))
        return [{"external_id": r["external_id"], "performed_at": r["performed_at"], "exercises": exercises[r["id"]]}
                for r in rows]

    def has_workout(self, external_id: str) -> bool:
        found = self.client.table("workout_sessions").select("id").eq("external_id", external_id).execute().data
        return bool(found)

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
        found = self.client.table("workout_sessions").select("id, external_id, notes").in_("id", ids).execute().data
        notes = {r["id"]: r["notes"] for r in found}
        keys = {r["id"]: r["external_id"] for r in found}
        return [
            {"id": key, "external_id": keys.get(key), **{k: v for k, v in heads[key].items() if v is not None},
             **({"notes": notes[key]} if notes.get(key) else {}), "sets": by_workout[key]}
            for key in ids
        ]
