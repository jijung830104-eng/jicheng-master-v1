import io
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from lecture.config import Settings
from lecture.llm import EchoLLM
from lecture.pipeline import Pipeline
from lecture.store import SessionStore
from lecture.stt import Utterance
from server import create_app


class FakeSTT:
    name = "fake"

    def __init__(self):
        self.calls = []

    def transcribe(self, audio_path: Path, language: str):
        self.calls.append((audio_path, language))
        return [Utterance("Welcome to Module 6.", 0.0, 2.5), Utterance("Let's talk about ecosystems.", 2.5, 5.0)]


@pytest.fixture
def client(tmp_path):
    settings = Settings(sessions_dir=tmp_path / "sessions", profile_path=tmp_path / "nope.md", glossary_path=tmp_path / "nope.json")
    stt = FakeSTT()
    pipe = Pipeline(settings, SessionStore(settings.sessions_dir), stt, EchoLLM())
    app = create_app(settings, pipe)
    c = TestClient(app)
    c.stt = stt
    return c


def test_audio_chunk_flow(client, tmp_path):
    sid = client.post("/api/sessions", json={"title": "Module 6"}).json()["id"]
    r = client.post(f"/api/sessions/{sid}/chunk", files={"file": ("c.webm", io.BytesIO(b"\x1aE\xdf\xa3fake"), "audio/webm")}, data={"offset": "30"})
    assert r.status_code == 200, r.text
    added = r.json()["added"]
    assert [a["en"] for a in added] == ["Welcome to Module 6.", "Let's talk about ecosystems."]
    assert added[0]["ko"] == "[ko] Welcome to Module 6."
    assert added[0]["start"] == 30.0 and added[1]["end"] == 35.0
    assert client.stt.calls[0][1] == "en"
    assert (tmp_path / "sessions" / sid / "audio" / "0001.webm").exists()

    seg = client.get(f"/api/sessions/{sid}/segments", params={"since": 1}).json()
    assert seg["total"] == 2 and len(seg["segments"]) == 1

    p = client.post(f"/api/sessions/{sid}/predict").json()
    assert len(p["items"]) == 3

    s = client.post(f"/api/sessions/{sid}/summary").json()["summary_md"]
    assert s.startswith("# 1. 상세 강의록")

    md = client.get(f"/api/sessions/{sid}/export.md").text
    assert "## 원문 transcript" in md and "- EN: Welcome to Module 6." in md
    js = client.get(f"/api/sessions/{sid}/export.json").json()
    assert js["summary_md"] == s and js["segments"][1]["id"] == "s2"
    assert (tmp_path / "sessions" / sid / f"{sid}.md").exists()


def test_text_flow_and_errors(client):
    sid = client.post("/api/sessions", json={}).json()["id"]
    assert client.post(f"/api/sessions/{sid}/predict").status_code == 400
    r = client.post(f"/api/sessions/{sid}/text", json={"text": "  hello world  "})
    assert r.json()["added"][0]["en"] == "hello world"
    assert client.post(f"/api/sessions/{sid}/text", json={"text": "   "}).json()["added"] == []
    assert client.get("/api/sessions/nope").status_code == 404
    assert client.post(f"/api/sessions/{sid}/chunk", files={"file": ("c.webm", io.BytesIO(b""), "audio/webm")}).status_code == 400
    assert client.get("/api/sessions").json()[0]["id"] == sid
    assert client.get("/").status_code == 200
