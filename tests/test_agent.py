"""The agent loop and the confirmation, with a scripted model and a fake database."""

from types import SimpleNamespace as NS

import pytest

from workout_agent import agent as agent_module
from workout_agent import log as log_module
from workout_agent.agent import Agent
from workout_agent.conventions import Conventions

WORKOUT = {"type": "lower", "performed_at": "2026-12-16T07:10-05:00", "sets": [{"exercise": "squat", "set": 1, "reps": 5}]}


class FakeDB:
    def __init__(self, logged=()):
        self.saved = []
        self.logged = list(logged)  # external_ids already saved

    def same_day_workouts(self, key):
        return [{"external_id": k, "performed_at": None, "exercises": ["squat"]}
                for k in self.logged if k == key or k.startswith(f"{key}-")]

    def has_workout(self, external_id):
        return external_id in self.logged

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

    def schedules(self, day):
        self.asked_day = day
        return [{"routine": "base", "sessions": ["leg"], "current": {"starts_on": day, "plan": {}, "done": []}}]

    def save_schedule(self, routine, starts_on, ends_on, plan, notes):
        self.saved.append({"routine": routine, "starts_on": starts_on, "ends_on": ends_on, "plan": plan, "notes": notes})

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
    assert agent.save().startswith("Saved") and db.saved == [{**WORKOUT, "external_id": "2026-12-16-lower"}]
    assert not agent.pending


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


@pytest.mark.parametrize("logged, same_day, status, key, overwrite", [
    ([], None, "ready", "2026-12-16-lower", False),  # the first of the day keeps the plain key
    (["2026-12-16-lower"], None, "already logged", None, None),  # stop and ask: another, or a correction?
    (["2026-12-16-lower"], "another", "ready", "2026-12-16-lower-2", False),
    (["2026-12-16-lower", "2026-12-16-lower-2"], "another", "ready", "2026-12-16-lower-3", False),
    (["2026-12-16-lower", "2026-12-16-lower-2"], "2026-12-16-lower-2", "ready", "2026-12-16-lower-2", True),
    (["2026-12-15-lower"], "2026-12-15-lower", "ready", "2026-12-15-lower", True),  # a correction can move the day
    ([], "2026-12-16-lower-9", "no workout is saved", None, None),
])
def test_workouts_of_the_same_kind_on_one_day(monkeypatch, logged, same_day, status, key, overwrite):
    monkeypatch.setattr(log_module, "read_log", lambda *a: (WORKOUT, []))
    result = log_module.prepare(None, FakeDB(logged), "notes", True, same_day)
    assert status in result["status"]
    if key:
        assert result["workout"]["external_id"] == key and result["overwrite"] == overwrite


def test_a_key_may_end_in_a_number_of_its_own():
    assert log_module.next_key("2026-12-16-day-2", [{"external_id": "2026-12-16-day-2"}]) == "2026-12-16-day-2-2"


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
    assert db.saved == [{**WORKOUT, "external_id": "2026-12-16-lower"}]


def test_the_schedule_is_for_today_unless_a_day_is_given():
    db = FakeDB()
    client, _ = scripted(calls("get_schedule"), says("ok"), calls("get_schedule", day="2027-01-04"), says("ok"))
    agent = Agent(client, db)
    agent.ask("what's left this week?")
    assert db.asked_day == agent.system.rsplit(" ", 1)[-1].rstrip(".")
    agent.ask("and next week?")
    assert db.asked_day == "2027-01-04"


@pytest.mark.parametrize(("answer", "reply", "saved"), [("y", "Saved.", 1), ("n", "Declined by the user.", 0)])
def test_a_schedule_is_saved_only_if_the_user_confirms(monkeypatch, answer, reply, saved):
    monkeypatch.setattr(agent_module, "confirm", lambda _: answer == "y")
    plan = {"mon": [{"session": "leg", "time": "am"}], "targets": [{"session": "leg", "times": 2}]}
    db = FakeDB()
    client, requests = scripted(
        calls("save_schedule", routine="base", starts_on="2026-12-28", ends_on="2027-01-03", plan=plan), says("ok")
    )
    Agent(client, db).ask("plan next week")
    assert requests[1]["messages"][-1]["content"][0]["content"] == reply
    assert db.saved == [{"routine": "base", "starts_on": "2026-12-28", "ends_on": "2027-01-03", "plan": plan, "notes": None}][:saved]
