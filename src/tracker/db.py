"""Postgres: connection, migrations and loading the YAML files."""

import os
import subprocess
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import psycopg
from dotenv import load_dotenv
from psycopg import sql
from psycopg.types.json import Jsonb

from tracker.validate import REPO_ROOT

MIGRATIONS_DIR = REPO_ROOT / "sql" / "migrations"
VIEWS_DIR = REPO_ROOT / "sql" / "views"

# Views that no longer have a file. Older databases may still have them, and they
# would block dropping the views they depend on. The newest goes first.
RETIRED_VIEWS = ["v_last_session"]

# Any constant works, it only has to be the same for every run.
MIGRATE_LOCK = 7_203_114


class ConfigError(Exception):
    """The environment is not set up."""


def connect() -> psycopg.Connection:
    """Connect to DATABASE_URL, from the environment or else from .env."""
    load_dotenv(REPO_ROOT / ".env")  # does not override the environment
    url = os.environ.get("DATABASE_URL")
    if not url:
        raise ConfigError("DATABASE_URL is not set, see .env.example")
    # Prepared statements do not work through a transaction pooler such as Supabase's.
    return psycopg.connect(url, prepare_threshold=None, connect_timeout=15)


# --- migrations --------------------------------------------------------------


def migrate(
    conn: psycopg.Connection, migrations_dir: Path = MIGRATIONS_DIR, views_dir: Path = VIEWS_DIR
) -> list[str]:
    """Apply pending migrations, recreate the views and return the applied versions.

    All of it is one transaction, so a failure leaves the database as it was.
    """
    views = sorted(views_dir.glob("*.sql"))
    applied = []
    with conn.transaction():
        conn.execute("select pg_advisory_xact_lock(%s)", [MIGRATE_LOCK])
        conn.execute(
            "create table if not exists schema_migrations ("
            "version text primary key, applied_at timestamptz not null default now())"
        )
        conn.execute("alter table schema_migrations enable row level security")
        done = {row[0] for row in conn.execute("select version from schema_migrations")}

        # Views go first: a migration cannot change a column that a view uses.
        current = [path.stem.split("_", 1)[1] for path in views]  # 01_v_sets.sql -> v_sets
        for name in RETIRED_VIEWS + current[::-1]:
            conn.execute(sql.SQL("drop view if exists {}").format(sql.Identifier(name)))
        for path in sorted(migrations_dir.glob("*.sql")):
            if path.stem not in done:
                conn.execute(path.read_text(encoding="utf-8"))
                conn.execute("insert into schema_migrations (version) values (%s)", [path.stem])
                applied.append(path.stem)
        for path in views:
            conn.execute(path.read_text(encoding="utf-8"))
    return applied


# --- loading -----------------------------------------------------------------


@dataclass
class CatalogLoad:
    upserted: int = 0
    deactivated: list[str] = field(default_factory=list)


def load_exercises(conn: psycopg.Connection, catalog: dict[str, Any]) -> CatalogLoad:
    """Upsert a validated catalog. Exercises missing from it are deactivated, not deleted."""
    exercises = catalog["exercises"]
    with conn.transaction():
        for exercise in exercises:
            refs = exercise.get("refs")
            conn.execute(
                """
                insert into exercises (
                    id, name, category, equipment, unilateral, refs, cue, active
                ) values (
                    %(id)s, %(name)s, %(category)s, %(equipment)s::text[],
                    %(unilateral)s, %(refs)s, %(cue)s, true
                )
                on conflict (id) do update set
                    name = excluded.name,
                    category = excluded.category,
                    equipment = excluded.equipment,
                    unilateral = excluded.unilateral,
                    refs = excluded.refs,
                    cue = excluded.cue,
                    active = true
                """,
                {
                    **exercise,
                    "refs": None if refs is None else Jsonb(refs),
                    "cue": exercise.get("cue"),
                },
            )
        rows = conn.execute(
            """
            update exercises set active = false
            where active and id <> all(%s::text[])
            returning id
            """,
            [[exercise["id"] for exercise in exercises]],
        ).fetchall()
    return CatalogLoad(len(exercises), sorted(row[0] for row in rows))


def load_plan(conn: psycopg.Connection, plan: dict[str, Any], git_sha: str | None) -> None:
    """Upsert a validated plan."""
    with conn.transaction():
        conn.execute(
            """
            insert into plans (id, start_date, end_date, phase, doc, git_sha)
            values (%s, %s, %s, %s, %s, %s)
            on conflict (id) do update set
                start_date = excluded.start_date,
                end_date = excluded.end_date,
                phase = excluded.phase,
                doc = excluded.doc,
                git_sha = excluded.git_sha,
                loaded_at = now()
            """,
            [plan["id"], plan["start"], plan["end"], plan.get("phase"), Jsonb(plan), git_sha],
        )


def git_state(path: Path) -> tuple[str | None, bool]:
    """Return the current commit of the repo around `path`, and whether it holds this content."""

    def git(*args: str) -> str | None:
        command = ["git", "-C", str(path.resolve().parent), *args]
        try:
            run = subprocess.run(command, capture_output=True, text=True, check=False)
        except OSError:  # git is not installed
            return None
        return run.stdout.strip() if run.returncode == 0 else None

    sha = git("rev-parse", "HEAD")
    status = git("status", "--porcelain", "--ignored", "--", path.name)
    return sha, sha is not None and status == ""
