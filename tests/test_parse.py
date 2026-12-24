"""The request the SDK really sends, and what comes back through it. No network."""

import json
from datetime import date

import anthropic
import httpx2
import pytest

from workout_agent.agent import Agent
from workout_agent.conventions import Conventions
from workout_agent.parse import ModelError, ParsedLog, parse_notes
from test_agent import FakeDB

ANSWER = {"day": "2026-12-14", "time": None, "routine_session": "leg", "session_type": "lower", "note": None, "unclear": [], "entries": [
    {"written_name": "b squat", "exercise": "b_splitsquat", "sets": None, "reps": 6, "duration_s": None,
     "distance_m": None, "weight": 30, "weight_unknown": False, "equipment": None, "weight_is": None, "side": None, "note": None}]}


def client(text: str, sent: list, stop_reason="end_turn") -> anthropic.Anthropic:
    def answer(request):
        sent.append((dict(request.headers), json.loads(request.content)))
        return httpx2.Response(200, json={
            "id": "msg_1", "type": "message", "role": "assistant", "model": "claude-opus-5-5", "stop_reason": stop_reason,
            "stop_sequence": None, "content": [{"type": "text", "text": text}], "usage": {"input_tokens": 1, "output_tokens": 1}})
    return anthropic.Anthropic(
        api_key="test", http_client=anthropic.DefaultHttpxClient(transport=httpx2.MockTransport(answer)))


def parse(c):
    return parse_notes(c, "b squat 30x6", library=[], routine_sessions={}, session_types=[], load_types=[],
                       conventions=Conventions(), today=date(2026, 12, 19))


def test_parse_round_trip():
    sent = []
    assert parse(client(json.dumps(ANSWER), sent)) == ParsedLog.model_validate(ANSWER)
    headers, body = sent[0]
    assert body["output_config"]["format"]["type"] == "json_schema" and body["output_config"]["effort"] == "medium"
    assert body["fallbacks"] == "default" and "server-side-fallback" in headers["anthropic-beta"]
    assert "Saturday 2026-12-19" in body["messages"][0]["content"]


def test_a_refusal_is_an_error():
    with pytest.raises(ModelError):
        parse(client(json.dumps(ANSWER), [], stop_reason="refusal"))


def test_agent_request(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    sent = []
    assert Agent(client("Hi.", sent), FakeDB()).ask("hello") == "Hi."
    tools = {t["name"]: t for t in sent[0][1]["tools"]}
    assert set(tools) == {"get_routine", "get_history", "log_notes", "get_schedule", "save_schedule", "remember"}
    assert tools["save_schedule"]["input_schema"]["properties"]["plan"]["type"] == "object"
    assert tools["log_notes"]["input_schema"]["required"] == ["notes"]
