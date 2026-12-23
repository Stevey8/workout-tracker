import re
from datetime import date

import pytest

from workout_agent.conventions import Conventions
from workout_agent.convert import not_logged, review, to_workout, total_lb
from workout_agent.parse import Entry, ParsedLog

TODAY = date(2026, 12, 19)
LOAD_TYPES = ["band", "barbell", "dumbbell_pair", "dumbbell_single", "machine", "trap_bar"]
LIBRARY = [
    {"slug": "back_squat", "log_format": "weight_reps", "laterality": "bilateral"},
    {"slug": "split_squat", "log_format": "weight_reps", "laterality": "per_side"},
    {"slug": "pull_up", "log_format": "bodyweight_reps", "laterality": "bilateral"},
    {"slug": "side_plank", "log_format": "hold", "laterality": "per_side"},
    {"slug": "wrist_routine", "log_format": "bodyweight_reps", "laterality": "per_side", "is_composite": True},
]
ROUTINE = {"slug": "base", "sessions": {"leg": {"type": "lower", "exercises": ["back_squat", "pull_up"]}}}
MINE = Conventions(
    default_sets=3,
    weight_written_as={"barbell": "per_side", "dumbbell_pair": "per_side", "trap_bar": "per_side"},
    bar_lb={"barbell": 45},
    equipment={"back_squat": "barbell", "split_squat": "dumbbell_pair"},
)


def entry(exercise, **fields) -> Entry:
    return Entry(**{**dict.fromkeys(Entry.model_fields), "written_name": exercise or "??", "exercise": exercise, "weight_unknown": False, **fields})


def convert(*entries, conventions=MINE, **fields):
    log = ParsedLog(**{"day": "2026-12-14", "time": None, "routine_session": None, "session_type": "lower", "note": None,
                       "unclear": [], **fields}, entries=list(entries))
    return to_workout(log, library=LIBRARY, load_types=LOAD_TYPES, conventions=conventions, today=TODAY,
                      routine=ROUTINE, session_types=["lower", "core", "full_body"])


def table(workout, names={}, missing=(), usual={}):
    """The cells of the review table, header first."""
    lines = review(workout, names, missing, usual).split("\n")[2:]
    return [re.split(r"  +", line) for line in lines if line and not line.startswith("-")]


@pytest.mark.parametrize("weight, load_type, weight_is, total", [
    (60, "barbell", None, 165),
    (30, "dumbbell_pair", None, 60),
    (40, "machine", None, 40),
    (165, "barbell", "total", 165),  # the notes beat the convention
    (20, "machine", "per_side", 40),
])
def test_total(weight, load_type, weight_is, total):
    assert total_lb(weight, load_type, MINE, weight_is) == total


def test_the_same_notes_mean_something_else_for_another_user():
    other = Conventions(default_sets=5, equipment={"back_squat": "barbell"})
    workout, questions = convert(entry("back_squat", weight=165, reps=5), conventions=other)
    assert not questions
    assert [(s["set"], s["load_lb"]) for s in workout["sets"]] == [(i, 165) for i in range(1, 6)]


def test_per_side_is_one_row_per_side():
    workout, questions = convert(entry("split_squat", weight=30, reps=6))
    assert not questions
    assert [(s["set"], s["side"]) for s in workout["sets"]] == [(i, s) for i in (1, 2, 3) for s in ("left", "right")]
    assert workout["sets"][0] == {
        "exercise": "split_squat", "set": 1, "side": "left", "reps": 6, "load_lb": 60, "load_type": "dumbbell_pair"}


def test_naming_a_composite_is_enough():
    workout, questions = convert(entry("wrist_routine"))
    assert not questions
    assert workout["sets"] == [{"exercise": "wrist_routine", "set": 1, "side": s, "reps": 1} for s in ("left", "right")]


def test_sides_that_differ_share_set_numbers():
    workout, _ = convert(
        entry("split_squat", weight=30, reps=8, sets=2),
        entry("split_squat", weight=30, reps=8, sets=1, side="left"),
        entry("split_squat", weight=30, reps=6, sets=1, side="right"))
    assert [(s["set"], s["side"], s["reps"]) for s in workout["sets"][-2:]] == [(3, "left", 8), (3, "right", 6)]


def test_set_numbers_go_on_when_sets_differ():
    workout, _ = convert(entry("back_squat", weight=60, reps=6, sets=2), entry("back_squat", weight=60, reps=5, sets=1))
    assert [(s["set"], s["reps"]) for s in workout["sets"]] == [(1, 6), (2, 6), (3, 5)]


def test_a_forgotten_weight_is_saved_as_blank():
    workout, questions = convert(entry("back_squat", reps=5, weight_unknown=True))
    assert not questions
    assert workout["sets"][0] == {"exercise": "back_squat", "set": 1, "reps": 5, "load_type": "barbell"}
    assert table(workout)[1] == ["back_squat", "3", "5", "not recorded", "barbell"]


def test_bodyweight_and_holds_need_no_load():
    workout, questions = convert(entry("pull_up", reps=8, sets=1), entry("side_plank", duration_s=30, sets=1))
    assert not questions
    assert workout["sets"][0] == {"exercise": "pull_up", "set": 1, "reps": 8}
    assert workout["sets"][1] == {"exercise": "side_plank", "set": 1, "side": "left", "duration_s": 30}


@pytest.mark.parametrize("routine_session, session_type, expected", [
    ("leg", "lower", {"routine": "base", "routine_session": "leg"}),  # the type comes from the routine session
    ("leg", None, {"routine": "base", "routine_session": "leg"}),
    ("arm day", "core", {"type": "core"}),  # not a session of the routine
    (None, "core", {"type": "core"}),
    (None, None, {}),  # the database types it full_body
])
def test_a_workout_follows_the_routine_only_when_a_session_is_named(routine_session, session_type, expected):
    workout, questions = convert(entry("pull_up", reps=8), routine_session=routine_session, session_type=session_type)
    assert not questions
    assert {k: workout[k] for k in ("routine", "routine_session", "type") if k in workout} == expected


def test_notes_keep_their_exercise():
    workout, _ = convert(entry("back_squat", weight=60, reps=6, note="progress to 60x7"), note="slept badly")
    assert workout["notes"] == "slept badly; back_squat: progress to 60x7"


@pytest.mark.parametrize("log, question", [
    (lambda: convert(entry("pull_up", reps=8), day=None), "What date"),
    (lambda: convert(entry("pull_up", reps=8), day="2026-12-25"), "in the future"),
    (lambda: convert(entry("pull_up", reps=8), day="Monday"), "What date and time"),
    (lambda: convert(entry("pull_up", reps=8), session_type="leg_day"), "not one of your session types"),
    (lambda: convert(), "no sets"),
    (lambda: convert(entry(None, reps=8)), "not in your library"),
    (lambda: convert(entry("back_squat", reps=8)), "What weight"),
    (lambda: convert(entry("split_squat", reps=8, weight_unknown=True), conventions=Conventions(default_sets=3)), "What equipment"),
    (lambda: convert(entry("pull_up", reps=8, weight=25)), "What equipment"),
    (lambda: convert(entry("pull_up")), "How many reps"),
    (lambda: convert(entry("side_plank")), "How long"),
    (lambda: convert(entry("back_squat", reps=8, weight=50, equipment="trap_bar")), "trap_bar weigh"),
    (lambda: convert(entry("pull_up", reps=8), conventions=Conventions()), "How many sets"),
    (lambda: convert(entry("pull_up", reps=8), unclear=["Is 3x8 sets x reps?"]), "Is 3x8"),
])
def test_what_is_missing_is_asked(log, question):
    _, questions = log()
    assert len(questions) == 1 and question in questions[0]


def test_time_is_local_and_noon_when_unknown():
    assert convert(entry("pull_up", reps=8))[0]["performed_at"] == "2026-12-14T12:00:00-05:00"
    assert convert(entry("pull_up", reps=8), day="2026-07-01", time="18:30")[0]["performed_at"] == "2026-07-01T18:30:00-04:00"


def test_review_has_one_row_per_exercise():
    workout, _ = convert(
        entry("split_squat", weight=30, reps=10, sets=1), entry("split_squat", weight=30, reps=9, sets=1),
        entry("side_plank", duration_s=30), entry("pull_up", reps=8))
    assert table(workout, {"split_squat": "Split Squat"}) == [
        ["Exercise", "Sets", "Reps", "Total weight", "Equipment"],
        ["Split Squat (each side)", "2", "10, 9", "60 lb", "dumbbell pair"],
        ["side_plank (each side)", "3", "30 s", "-", "-"],
        ["pull_up", "3", "8", "-", "-"],
    ]


def test_review_splits_sides_that_differ():
    workout, _ = convert(
        entry("split_squat", weight=30, reps=6, side="left"), entry("split_squat", weight=25, reps=6, side="right"))
    assert [row[0] for row in table(workout)[1:]] == ["split_squat (left)", "split_squat (right)"]


def test_review_points_out_unusual_equipment():
    workout, _ = convert(entry("split_squat", weight=50, reps=6, equipment="barbell"))
    assert table(workout, usual={"split_squat": "dumbbell_pair"})[1][4] == "barbell (usually dumbbell pair)"


def test_not_logged_compares_with_the_routine_only_if_it_was_followed():
    workout = {"routine_session": "leg", "routine": "base", "sets": [{"exercise": "pull_up", "set": 1, "reps": 8}]}
    assert not_logged(workout, ROUTINE) == ["back_squat"]
    assert not_logged({**workout, "routine": None}, ROUTINE) == []
    assert "not logged: Squat" in review(workout, {"back_squat": "Squat"}, ["back_squat"])
