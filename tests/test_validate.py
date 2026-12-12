from pathlib import Path

import pytest
import yaml

from tracker.cli import main
from tracker.validate import load_yaml, validate

ROOT = Path(__file__).resolve().parents[1]
VALID = ROOT / "tests" / "fixtures" / "valid"
INVALID = ROOT / "tests" / "fixtures" / "invalid"

# fixture name, stage that must fail, text that must be in the single error
BAD_PLANS = [
    ("not_yaml", "yaml", "while parsing a flow sequence"),
    ("duplicate_key", "yaml", "duplicate key 'a'"),
    ("bad_date", "schema", "$.start: '2026-02-30' is not a 'date'"),
    (
        "strength_missing_sets",
        "schema",
        "$.sessions.a.items[0].rx: 'sets' is a required property",
    ),
    (
        "wrong_rx_type",
        "schema",
        "$.sessions.a.items[0].rx.type: 'no_such_type' is not one of "
        "['strength', 'hold', 'contacts', 'distance', 'drill', 'carry']",
    ),
    (
        "distance_meters_and_minutes",
        "schema",
        "$.sessions.a.items[0].rx: exactly one of these is required: meters, minutes",
    ),
    (
        "unknown_exercise",
        "references",
        "$.sessions.a.items[0].exercise_id: unknown exercise 'no_such_exercise'",
    ),
    ("bad_reps", "schema", "$.sessions.a.items[0].rx.reps: '8-10' is not a whole number from 1"),
    ("bad_unit", "schema", "$.sessions.a.items[0].rx.unit: 'stone' is not one of"),
    (
        "negative_load",
        "schema",
        "$.sessions.a.items[0].rx.load: -1 is less than the minimum of 0",
    ),
    (
        "bad_implement",
        "schema",
        "$.sessions.a.items[0].rx.implement: 'no_such_implement' is not one of",
    ),
    ("reps_min_above_max", "references", "$.sessions.a.items[0].rx.reps: min 10 is above max 8"),
    ("distance_not_cardio", "references", "$.sessions.a.items[0].rx.type: distance is for cardio"),
    ("duplicate_order", "references", "$.sessions.a.items[1].order: duplicate order 1"),
    ("missing_session", "references", "$.schedule[0].session: unknown session 'no_such_session'"),
]

BAD_CATALOGS = [
    ("exercises_bad_slug", "schema", "$.exercises[0].id: 'Bad-Slug' does not match"),
    (
        "exercises_bad_equipment",
        "schema",
        "$.exercises[0].equipment[0]: 'no_such_implement' is not one of",
    ),
    ("exercises_duplicate_id", "references", "$.exercises[1].id: duplicate id 'sample_lift'"),
]


def test_valid_fixture_passes():
    result = validate(VALID / "plan.yaml", VALID / "exercises.yaml")
    assert result.errors == []
    assert result.ok


@pytest.mark.parametrize("plan", sorted((ROOT / "plans").glob("*.yaml")), ids=lambda p: p.name)
def test_repo_plans_pass(plan):
    assert validate(plan).errors == []


@pytest.mark.parametrize(("name", "stage", "message"), BAD_PLANS)
def test_invalid_plan(name, stage, message):
    result = validate(INVALID / f"{name}.yaml", VALID / "exercises.yaml")
    assert result.failed_stage == stage
    assert len(result.errors) == 1
    assert message in result.errors[0]


@pytest.mark.parametrize(("name", "stage", "message"), BAD_CATALOGS)
def test_invalid_catalog(tmp_path, name, stage, message):
    # A plan without items, so that only the catalog can fail.
    plan = tmp_path / "plan.yaml"
    plan.write_text("id: 2026-01\nstart: 2026-01-01\nend: 2026-01-31\nschedule: []\nsessions: {}\n")
    result = validate(plan, INVALID / f"{name}.yaml")
    assert result.failed_stage == stage
    assert len(result.errors) == 1
    assert message in result.errors[0]


def test_rx_errors_come_only_from_the_chosen_type():
    result = validate(INVALID / "rx_fields_of_other_type.yaml", VALID / "exercises.yaml")
    assert result.failed_stage == "schema"
    assert len(result.errors) == 2
    assert any("'seconds' is a required property" in error for error in result.errors)
    assert any("'reps' was unexpected" in error for error in result.errors)


def test_until_stops_before_later_stages():
    plan, catalog = INVALID / "unknown_exercise.yaml", VALID / "exercises.yaml"
    assert validate(plan, catalog, until="schema").ok
    assert not validate(plan, catalog).ok


def test_loader_keeps_dates_and_video_timestamps_as_text(tmp_path):
    path = tmp_path / "sample.yaml"
    path.write_text("date: 2026-01-01\nt: 21:00\ncount: 3\n")
    assert load_yaml(path) == {"date": "2026-01-01", "t": "21:00", "count": 3}


@pytest.mark.parametrize("value", [".nan", ".inf"])
def test_loader_rejects_numbers_json_cannot_hold(tmp_path, value):
    path = tmp_path / "sample.yaml"
    path.write_text(f"load: {value}\n")
    with pytest.raises(yaml.YAMLError, match="not a finite number"):
        load_yaml(path)


def test_cli_exit_codes(capsys):
    catalog = ["--exercises", str(VALID / "exercises.yaml")]
    assert main(["validate", str(VALID / "plan.yaml"), *catalog]) == 0
    assert "OK" in capsys.readouterr().out

    assert main(["validate", str(INVALID / "unknown_exercise.yaml"), *catalog]) == 1
    assert "unknown exercise 'no_such_exercise'" in capsys.readouterr().err

    assert main(["validate", "no_such_file.yaml", *catalog]) == 1
    assert "no_such_file.yaml" in capsys.readouterr().err
