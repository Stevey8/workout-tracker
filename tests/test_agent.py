"""The agent loop and the confirmation, with a scripted model and a fake database."""

from types import SimpleNamespace as NS

import pytest

from workout_agent import agent as agent_module
from workout_agent import log as log_module
from workout_agent.agent import Agent
from workout_agent.conventions import Conventions

WORKOUT = {"type": "lower", "performed_at": "x", "sets": [{"exercise": "squat", "set": 1, "reps": 5}]}


class FakeDB:
    def __init__(self):
        self.saved = []

    def library(self):
        return [{"slug": "squat", "name": "Squat"}, {"slug": "lunge", "name": "Lunge"}]

    def load_types(self):
        return ["barbell"]

    def session_types(self):
        return [{"slug": "lower", "name": "Lower (leg)", "category": "strength"}]

    def time_zone(self):
        return None

    def routine(self):
        return {"slug": "base", "sessions": {"leg": {"type": "lower", "exercises": ["squat", "lunge"]}}}

    def usual_session_types(self):
        return {"squat": "lower"}

    def history(self, exercise, session, workouts):
        return [{"session_type": session, "sets": []}]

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


def test_the_model_cannot_save_only_the_user_can(monkeypatch):
    monkeypatch.setattr(log_module, "read_log", lambda *a: (WORKOUT, []))
    client, requests = scripted(calls("log_notes", notes="squat", finished=True), says("Looks right. Type y to save."))
    db = FakeDB()
    agent = Agent(client, db)
    assert agent.ask("log it") == "Looks right. Type y to save."
    shown = requests[1]["messages"][-1]["content"][0]["content"]
    assert "Squat" in shown and "waiting for them to type y" in shown  # the model sees the table
    assert not db.saved and agent.pending
    assert agent.save().startswith("Saved") and db.saved == [WORKOUT] and not agent.pending


def test_new_notes_replace_the_workout_waiting(monkeypatch):
    monkeypatch.setattr(log_module, "read_log", lambda *a: (WORKOUT, ["What date?"]))
    agent = Agent(scripted(calls("log_notes", notes="squat", finished=True), says("When?"))[0], FakeDB())
    agent.pending.update(workout={"old": 1}, overwrite=False)
    agent.ask("actually")
    assert not agent.pending


@pytest.mark.parametrize("exercises, routine, finished, shown", [
    (["squat"], "base", False, False),  # the routine session has more
    (["squat"], "base", True, True),  # the user says they are done
    (["squat", "lunge"], "base", False, True),  # everything in the routine session is logged
    (["squat", "lunge"], None, False, False),  # no routine to compare with
])
def test_the_table_comes_when_the_session_is_finished(monkeypatch, exercises, routine, finished, shown):
    workout = {"routine_session": "leg", "routine": routine, "performed_at": "x", "sets": [{"exercise": e, "set": 1, "reps": 5} for e in exercises]}
    monkeypatch.setattr(log_module, "read_log", lambda *a: (workout, []))
    assert (log_module.prepare(None, FakeDB(), "notes", finished)["status"] == "ready") == shown


def test_open_questions_come_first(monkeypatch):
    monkeypatch.setattr(log_module, "read_log", lambda *a: (WORKOUT, ["What date?"]))
    assert log_module.prepare(None, FakeDB(), "squat")["status"] == "questions"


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


def test_typing_y_saves_through_code(monkeypatch):
    from workout_agent.cli import converse

    monkeypatch.setattr(log_module, "read_log", lambda *a: (WORKOUT, []))
    replies = iter(["y"])
    monkeypatch.setattr("builtins.input", lambda _: next(replies))
    client = scripted(calls("log_notes", notes="squat", finished=True), says("Type y to save."))[0]
    db = FakeDB()
    converse(Agent(client, db), "log this", until_saved=True)
    assert db.saved == [WORKOUT]
