import json
from decimal import Decimal
from pathlib import Path

import psycopg
import pytest

from tracker import db
from tracker.cli import main
from tracker.validate import load_yaml

ROOT = Path(__file__).resolve().parents[1]
FIXTURES = ROOT / "tests" / "fixtures"
CATALOG = FIXTURES / "valid" / "exercises.yaml"
PLAN = FIXTURES / "valid" / "plan.yaml"

pytestmark = pytest.mark.db


@pytest.fixture
def loaded(conn):
    """Connection to a database with the sample catalog."""
    db.load_exercises(conn, load_yaml(CATALOG))
    return conn


def insert(conn, table, **values):
    columns = ", ".join(values)
    marks = ", ".join(["%s"] * len(values))
    query = f"insert into {table} ({columns}) values ({marks}) returning id"
    return conn.execute(query, list(values.values())).fetchone()[0]


def add_workout(conn, date="2026-01-05", session_id="full", status="done"):
    return insert(conn, "workouts", date=date, session_id=session_id, status=status)


def add_set(conn, workout_id, **values):
    defaults = {"exercise_id": "sample_lift", "set_number": 1, "source": "manual"}
    return insert(conn, "sets", workout_id=workout_id, **(defaults | values))


def loads(conn, set_id):
    query = "select load_lb, total_load_lb from v_sets where id = %s"
    return conn.execute(query, [set_id]).fetchone()


# --- migrations --------------------------------------------------------------


def test_migrate_from_empty_then_again_is_a_no_op(empty_conn):
    assert db.migrate(empty_conn) == ["001_init"]
    before = empty_conn.execute("select * from schema_migrations").fetchall()

    assert db.migrate(empty_conn) == []
    assert empty_conn.execute("select * from schema_migrations").fetchall() == before
    views = empty_conn.execute("select viewname from pg_views where schemaname = 'public'")
    assert {row[0] for row in views} == {"v_sets", "v_last_session", "v_progress"}


def test_failed_migration_changes_nothing(empty_conn, tmp_path):
    (tmp_path / "001_good.sql").write_text("create table good (id int);")
    (tmp_path / "002_bad.sql").write_text("create table bad (id no_such_type);")
    with pytest.raises(psycopg.errors.UndefinedObject):
        db.migrate(empty_conn, migrations_dir=tmp_path)
    tables = empty_conn.execute("select * from pg_tables where schemaname = 'public'")
    assert tables.fetchall() == []


def test_implements_match_the_exercise_schema(conn):
    schema = json.loads((ROOT / "schema" / "exercises.schema.json").read_text())
    allowed = schema["$defs"]["exercise"]["properties"]["default_implement"]["enum"]
    rows = dict(conn.execute("select id, base_weight_lb from implements").fetchall())
    assert set(rows) == set(allowed)
    assert {id for id, weight in rows.items() if weight is not None} == {"barbell"}
    assert rows["barbell"] == 45


def test_other_roles_see_no_rows(loaded):
    """As on Supabase, where the API roles have grants on the public schema."""
    add_set(loaded, add_workout(loaded), reps=5)
    with loaded.transaction(force_rollback=True):
        loaded.execute("create role tracker_test_reader")
        loaded.execute("grant select on all tables in schema public to tracker_test_reader")
        loaded.execute("set local role tracker_test_reader")
        for name in ("schema_migrations", "implements", "exercises", "workouts", "sets"):
            assert loaded.execute(f"select count(*) from {name}").fetchone() == (0,)
        for name in ("v_sets", "v_last_session", "v_progress"):
            assert loaded.execute(f"select count(*) from {name}").fetchone() == (0,)


# --- loading -----------------------------------------------------------------


def test_load_catalog_is_idempotent(conn):
    catalog = load_yaml(CATALOG)
    first = db.load_exercises(conn, catalog)
    rows = conn.execute("select * from exercises order by id").fetchall()
    assert first.upserted == len(rows) == len(catalog["exercises"])

    assert db.load_exercises(conn, catalog) == first
    assert conn.execute("select * from exercises order by id").fetchall() == rows

    lift = conn.execute(
        "select equipment, default_implement, refs, active from exercises where id = 'sample_lift'"
    ).fetchone()
    assert lift == (["sample_bar"], "barbell", catalog["exercises"][0]["refs"], True)


def test_load_catalog_updates_changed_fields(loaded):
    catalog = load_yaml(CATALOG)
    catalog["exercises"][0]["name"] = "Renamed Lift"
    del catalog["exercises"][0]["cue"]
    db.load_exercises(loaded, catalog)
    row = loaded.execute("select name, cue from exercises where id = 'sample_lift'").fetchone()
    assert row == ("Renamed Lift", None)


def test_removed_exercise_is_deactivated_and_can_return(loaded):
    set_id = add_set(loaded, add_workout(loaded), reps=5)
    catalog = load_yaml(CATALOG)
    removed = {"exercises": [e for e in catalog["exercises"] if e["id"] != "sample_lift"]}
    query = "select active from exercises where id = 'sample_lift'"

    assert db.load_exercises(loaded, removed).deactivated == ["sample_lift"]
    assert loaded.execute(query).fetchone() == (False,)
    assert loaded.execute("select id from v_sets").fetchall() == [(set_id,)]
    assert db.load_exercises(loaded, removed).deactivated == []

    db.load_exercises(loaded, catalog)
    assert loaded.execute(query).fetchone() == (True,)


def test_load_plan_is_idempotent(conn):
    plan = load_yaml(PLAN)
    db.load_plan(conn, plan, "sha1")
    db.load_plan(conn, plan, "sha2")
    rows = conn.execute("select id, start_date::text, phase, doc, git_sha from plans").fetchall()
    assert rows == [("2026-01", "2026-01-01", "sample", plan, "sha2")]


# --- views -------------------------------------------------------------------


@pytest.mark.parametrize(
    ("values", "load_lb", "total_load_lb"),
    [
        # sample_lift defaults to per_side on a 45 lb barbell
        ({"load": 50, "unit": "lb"}, 50, 145),
        ({"load": 0, "unit": "lb"}, 0, 45),
        ({"load": 20, "unit": "kg"}, "44.092452437", "133.184904874"),
        ({"load": 50, "unit": "lb", "implement_id": "ez_bar"}, 50, None),
        ({"load": 50, "unit": "lb", "load_basis": "total", "implement_id": "ez_bar"}, 50, 50),
        ({"load": 50, "unit": "lb", "load_basis": "per_hand"}, 50, 50),
        ({"load": 1, "unit": "bw"}, None, None),
        ({}, None, None),
    ],
)
def test_total_load(loaded, values, load_lb, total_load_lb):
    set_id = add_set(loaded, add_workout(loaded), **values)
    expected = tuple(None if v is None else Decimal(v) for v in (load_lb, total_load_lb))
    assert loads(loaded, set_id) == expected


def test_last_session_is_the_latest_workout_per_session(loaded):
    old = add_workout(loaded, "2026-01-05")
    new = add_workout(loaded, "2026-01-12")
    empty = add_workout(loaded, "2026-01-08", session_id="pending")
    add_set(loaded, old, reps=5)
    add_set(loaded, new, reps=6)
    add_set(loaded, new, set_number=2, reps=7)
    rows = loaded.execute(
        "select session_id, workout_id, reps from v_last_session order by session_id, set_number"
    ).fetchall()
    assert rows == [("full", new, 6), ("full", new, 7), ("pending", empty, None)]


def test_progress(loaded):
    workout = add_workout(loaded)
    add_set(loaded, workout, set_number=1, reps=5, load=50, unit="lb")  # 145 total
    add_set(loaded, workout, set_number=2, reps=3, load=60, unit="lb")  # 165 total
    add_set(loaded, workout, set_number=3, reps=10)  # unknown load
    add_set(loaded, workout, exercise_id="sample_jump", reps=4)
    rows = loaded.execute(
        "select exercise_id, date::text, top_set_load_lb, total_reps, volume_lb "
        "from v_progress order by exercise_id"
    ).fetchall()
    assert rows == [
        ("sample_jump", "2026-01-05", None, 4, None),
        ("sample_lift", "2026-01-05", 60, 18, 5 * 145 + 3 * 165),
    ]


# --- constraints -------------------------------------------------------------


@pytest.mark.parametrize(
    "values",
    [
        {"unit": "stone"},
        {"reps": -1},
        {"seconds": -1},
        {"distance_m": -1},
        {"load": -1},
        {"rpe": 0},
        {"rpe": 10.5},
        {"side": "middle"},
        {"load_basis": "bodyweight"},
        {"source": "import"},
    ],
    ids=str,
)
def test_bad_set_values_are_rejected(loaded, values):
    workout = add_workout(loaded)
    with pytest.raises(psycopg.errors.CheckViolation):
        add_set(loaded, workout, **values)


@pytest.mark.parametrize("side", [None, "left"])
def test_duplicate_set_is_rejected(loaded, side):
    workout = add_workout(loaded)
    add_set(loaded, workout, side=side)
    with pytest.raises(psycopg.errors.UniqueViolation):
        add_set(loaded, workout, side=side)
    add_set(loaded, workout, side="right")


def test_unknown_exercise_is_rejected(loaded):
    workout = add_workout(loaded)
    with pytest.raises(psycopg.errors.ForeignKeyViolation):
        add_set(loaded, workout, exercise_id="no_such_exercise")


def test_bad_workouts_are_rejected(loaded):
    add_workout(loaded)
    with pytest.raises(psycopg.errors.UniqueViolation):
        add_workout(loaded)
    with pytest.raises(psycopg.errors.CheckViolation):
        add_workout(loaded, session_id="other", status="planned")


# --- commands ----------------------------------------------------------------


def test_commands_on_the_repo_files(empty_url, monkeypatch, capsys):
    monkeypatch.setenv("DATABASE_URL", empty_url)
    assert main(["load", "exercises"]) == 1
    assert "tracker db migrate" in capsys.readouterr().err

    assert main(["db", "migrate"]) == 0
    assert "001_init" in capsys.readouterr().out
    assert main(["load", "exercises"]) == 0
    assert main(["load", "plan", str(ROOT / "plans" / "2026-12.yaml")]) == 0
    with psycopg.connect(empty_url) as conn:
        assert conn.execute("select id from plans").fetchall() == [("2026-12",)]


def test_load_refuses_invalid_files(empty_url, monkeypatch, capsys):
    monkeypatch.setenv("DATABASE_URL", empty_url)
    assert main(["db", "migrate"]) == 0
    bad_plan = str(FIXTURES / "invalid" / "unknown_exercise.yaml")
    bad_catalog = str(FIXTURES / "invalid" / "exercises_duplicate_id.yaml")
    assert main(["load", "plan", bad_plan, "--exercises", str(CATALOG)]) == 1
    assert main(["load", "exercises", "--exercises", bad_catalog]) == 1
    assert capsys.readouterr().err.count("FAILED at stage 'references'") == 2
    with psycopg.connect(empty_url) as conn:
        assert conn.execute("select count(*) from plans").fetchone() == (0,)
        assert conn.execute("select count(*) from exercises").fetchone() == (0,)
