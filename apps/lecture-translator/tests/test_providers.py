import json
import shutil
import subprocess
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

import pytest

from lecture.config import Settings
from lecture.models import Segment, Session
from lecture.stt import OpenAICompatibleSTT, to_wav16k


class _Handler(BaseHTTPRequestHandler):
    received = {}

    def do_POST(self):
        n = int(self.headers["Content-Length"])
        body = self.rfile.read(n)
        _Handler.received = {"path": self.path, "auth": self.headers.get("Authorization"), "body": body}
        out = json.dumps({"text": "a b", "segments": [{"text": " Hello there. ", "start": 0.0, "end": 1.2}, {"text": "", "start": 1.2, "end": 1.3}]})
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(out.encode())

    def log_message(self, *a):  # quiet
        pass


@pytest.fixture
def stt_server():
    srv = HTTPServer(("127.0.0.1", 0), _Handler)
    t = threading.Thread(target=srv.serve_forever, daemon=True)
    t.start()
    yield f"http://127.0.0.1:{srv.server_port}/v1"
    srv.shutdown()


def test_openai_compatible_stt(stt_server, tmp_path):
    audio = tmp_path / "c.webm"
    audio.write_bytes(b"\x1aE\xdf\xa3binary")
    utts = OpenAICompatibleSTT(stt_server, "sk-test", "whisper-1").transcribe(audio, "en")
    assert [u.text for u in utts] == ["Hello there."]
    assert utts[0].end == 1.2
    r = _Handler.received
    assert r["path"] == "/v1/audio/transcriptions"
    assert r["auth"] == "Bearer sk-test"
    assert b'name="model"' in r["body"] and b"whisper-1" in r["body"]
    assert b'name="language"' in r["body"] and b"verbose_json" in r["body"]
    assert b'filename="c.webm"' in r["body"] and b"audio/webm" in r["body"]


@pytest.mark.skipif(shutil.which("ffmpeg") is None, reason="ffmpeg not installed")
def test_to_wav16k_converts_browser_blob(tmp_path):
    src = tmp_path / "chunk.webm"
    subprocess.run(
        ["ffmpeg", "-y", "-loglevel", "error", "-f", "lavfi", "-i", "sine=frequency=440:duration=1", "-c:a", "libopus", str(src)],
        check=True,
    )
    wav = to_wav16k(src)
    assert wav.exists() and wav.suffix == ".wav"
    info = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "stream=sample_rate,channels", "-of", "csv=p=0", str(wav)], capture_output=True, text=True, check=True).stdout
    assert info.strip() == "16000,1"
    assert to_wav16k(src) == wav  # cached


class _FakeMessages:
    def __init__(self, log):
        self.log = log

    def create(self, **kw):
        self.log.append(kw)
        text = json.dumps({"items": [{"id": "s1", "translation": "안녕하세요"}]})
        return type("R", (), {"stop_reason": "end_turn", "content": [type("B", (), {"type": "text", "text": text})()]})()


def test_claude_translate_request_shape(monkeypatch, tmp_path):
    from lecture import llm as llm_mod

    log = []
    s = Settings(sessions_dir=tmp_path, profile_path=tmp_path / "p.md", glossary_path=tmp_path / "g.json")
    c = llm_mod.ClaudeLLM.__new__(llm_mod.ClaudeLLM)
    c.s = s
    c.client = type("C", (), {})()
    c.client.beta = type("Bt", (), {})()
    c.client.beta.messages = _FakeMessages(log)
    sess = Session.new(); seg = Segment(id="s1", en="Hello")
    sess.segments.append(seg)
    out = c.translate(sess, [seg], {"EMR": "EMR(전자의무기록)"})
    assert out[0].ko == "안녕하세요"
    kw = log[0]
    assert kw["model"] == "claude-opus-5-5"
    assert kw["betas"] == ["server-side-fallback-2026-07-01"] and kw["fallbacks"] == "default"
    assert kw["output_config"]["effort"] == "low"
    assert kw["output_config"]["format"]["type"] == "json_schema"
    assert "thinking" not in kw  # always-on adaptive thinking on this model
    assert kw["system"][0]["cache_control"] == {"type": "ephemeral"}
    assert "EMR(전자의무기록)" in kw["system"][0]["text"]
    assert "[s1] Hello" in kw["messages"][0]["content"]


def test_claude_refusal_raises(tmp_path):
    from lecture import llm as llm_mod

    r = type("R", (), {"stop_reason": "refusal", "content": [], "stop_details": type("D", (), {"category": "cyber"})()})()
    with pytest.raises(RuntimeError, match="cyber"):
        llm_mod.ClaudeLLM._text(r)
