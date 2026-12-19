"""The agent loop and the confirmation, with a scripted model and a fake database."""

from types import SimpleNamespace as NS

import pytest

from workout_agent import agent as agent_module
from workout_agent import log as log_module
from workout_agent.agent import Agent
from workout_agent.conventions import Conventions

WORKOUT = {"session": "leg", "performed_at": "x", "sets": [{"exercise": "squat", "set": 1, "reps": 5}]}


class FakeDB:
    def __init__(self):
        self.saved = []

    def library(self):
        return [{"slug": "squat"}]

    def load_types(self):
        return ["barbell"]

    def plan(self):
        return {"slug": "base", "started_on": None, "sessions": {"leg": ["squat"]}}

    def history(self, exercise, session, workouts):
        return [{"session_key": session, "sets": []}]

    def log_workout(self, workout, overwrite):
        self.saved.append(workout)
        return {"status": "logged"}


def scripted(*replies):
    """A client that gives these replies in order and records the requests."""
    requests, left = [], list(replies)

    def create(**request):
        requests.append({**request, "messages": list(request["messages"])})
        return left.pop(0)

    return NS(beta=NS(messages=NS(create=create))), requests


def says(text):
    return NS(stop_reason="end_turn", content=[NS(type="text", text=text)])


def calls(name, /, **arguments):
    return NS(stop_reason="tool_use", content=[NS(type="tool_use", id="t1", name=name, input=arguments)])


@pytest.fixture(autouse=True)
def in_empty_folder(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)


def test_tools_run_until_the_model_answers():
    client, requests = scripted(calls("get_history", session="leg"), says("You squatted."))
    assert Agent(client, FakeDB()).ask("last leg day?") == "You squatted."
    result = requests[1]["messages"][-1]["content"][0]
    assert result["tool_use_id"] == "t1" and "leg" in result["content"]


def test_a_failing_tool_is_reported_to_the_model():
    client, requests = scripted(calls("get_history", workouts="many"), says("Sorry."))
    Agent(client, FakeDB()).ask("x")
    assert requests[1]["messages"][-1]["content"][0]["is_error"]


@pytest.mark.parametrize("answer, saved", [("y", 1), ("", 0)])
def test_nothing_is_saved_without_a_yes(monkeypatch, answer, saved):
    monkeypatch.setattr(log_module, "read_log", lambda *a: (WORKOUT, []))
    monkeypatch.setattr("builtins.input", lambda _: answer)
    client, db = scripted(calls("log_notes", notes="squat"), says("ok"))[0], FakeDB()
    Agent(client, db).ask("log it")
    assert len(db.saved) == saved


def test_open_questions_block_saving(monkeypatch):
    monkeypatch.setattr(log_module, "read_log", lambda *a: (WORKOUT, ["What date?"]))
    db = FakeDB()
    assert log_module.save_log(None, db, "squat")["status"] == "questions" and not db.saved


@pytest.mark.parametrize("kind, name, value, answer, reply", [
    ("nickname", "sq", "squat", "y", "Saved"),
    ("nickname", "sq", "squat", "n", "Declined"),
    ("nickname", "sq", "bench", "y", "Not saved"),
    ("bar_lb", "barbell", "45", "y", "Saved"),
    ("equipment", "squat", "rock", "y", "Not saved"),
    ("default_sets", "", "4", "y", "Saved"),
])
def test_rules_are_checked_and_confirmed(monkeypatch, kind, name, value, answer, reply):
    monkeypatch.setattr(agent_module, "confirm", lambda _: answer == "y")
    client, requests = scripted(calls("remember", kind=kind, name=name, value=value), says("ok"))
    Agent(client, FakeDB()).ask("x")
    assert requests[1]["messages"][-1]["content"][0]["content"].startswith(reply)
    assert (Conventions.load() != Conventions()) == (reply == "Saved")
