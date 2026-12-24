"""Database helpers that need no database."""

import pytest

from workout_agent.db import in_last_order


@pytest.mark.parametrize(
    ("exercises", "last", "expected"),
    [
        (["lunge", "squat", "curl"], [], ["curl", "lunge", "squat"]),
        (["lunge", "squat", "curl"], ["squat", "lunge", "curl"], ["squat", "lunge", "curl"]),
        (["lunge", "squat", "curl", "bridge"], ["squat", "lunge"], ["squat", "lunge", "bridge", "curl"]),
        (["lunge", "squat"], ["deadlift", "squat", "lunge"], ["squat", "lunge"]),
    ],
    ids=["never done: alphabetical", "last order", "new ones last", "dropped ones left out"],
)
def test_exercises_read_in_the_order_last_done(exercises, last, expected):
    assert in_last_order(exercises, last) == expected
