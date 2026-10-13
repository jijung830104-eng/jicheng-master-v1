import json
from datetime import datetime
from pathlib import Path

from lecture.models import Prediction, Segment, Session, TopicPrediction
from lecture.render import render_prediction_md, render_session_md
from lecture.store import SessionStore

LEGACY_V1 = [
    {"start": 2.52, "end": 4.12, "text": "Regina, let's start with you.", "id": "s1",
     "en": "Regina, let's start with you.", "ko": "레지나 씨, 당신부터 시작하죠.", "t": "19:33:16", "speaker": None}
]
LEGACY_V2 = {
    "summary_md": "대표님의 배경...",
    "segments": [
        {"id": "s1", "en": "Hello, I'm Caroline.", "ko": "안녕하세요, 캐롤라인입니다.", "t": "22:06:23", "speaker": "강사"},
        {"id": "s2", "en": "revolution defining our era.", "ko": "우리 시대를 정의하는 혁명.", "t": "22:06:45", "speaker": "강사"},
    ],
}


def test_session_id_matches_legacy_naming():
    s = Session.new(now=datetime(2026, 6, 11, 22, 45, 14))
    assert s.id == "20260611_224514"


def test_load_legacy_v1_list():
    s = Session.from_dict(LEGACY_V1, "20260430_193327")
    assert s.id == "20260430_193327"
    assert s.segments[0].en == "Regina, let's start with you."
    assert s.segments[0].start == 2.52
    assert s.segments[0].ko.startswith("레지나")


def test_load_legacy_v2_dict_and_roundtrip():
    s = Session.from_dict(LEGACY_V2, "20260430_221155")
    assert s.summary_md == "대표님의 배경..."
    assert [x.id for x in s.segments] == ["s1", "s2"]
    assert s.segments[0].speaker == "강사"
    out = json.loads(s.to_legacy_json())
    assert set(out) == {"summary_md", "segments"}
    assert set(out["segments"][0]) == {"id", "en", "ko", "t", "speaker"}
    assert out["segments"][1]["ko"] == "우리 시대를 정의하는 혁명."


def test_v3_roundtrip_keeps_prediction():
    s = Session.new()
    s.add_segments([Segment(id="", en="a"), Segment(id="", en="b")])
    s.prediction = Prediction(context="ctx", items=[TopicPrediction("t", "q?", "l")], at="10:00:00")
    s2 = Session.from_dict(s.to_dict())
    assert [x.id for x in s2.segments] == ["s1", "s2"]
    assert s2.prediction.items[0].question == "q?"


def test_render_matches_legacy_layout():
    s = Session.from_dict(LEGACY_V2, "20260430_221155")
    md = render_session_md(s)
    assert md.startswith("# 회의록 20260430_221155\n\n## 요약·강의록 (AI 생성)\n")
    assert "## 원문 transcript" in md
    assert "**[22:06:23]**\n- EN: Hello, I'm Caroline.\n- KO: 안녕하세요, 캐롤라인입니다." in md


def test_render_prediction():
    p = Prediction(context="now here", items=[TopicPrediction("Topic A", "Why?", "ties to Jin-Q")])
    md = render_prediction_md(p)
    assert md.startswith("## 토픽 예측 가이드\n\nnow here\n\n1. **Topic A**")
    assert '— *"Why?"*' in md


def test_store_import_export(tmp_path: Path):
    legacy = tmp_path / "20260430_221155.json"
    legacy.write_text(json.dumps(LEGACY_V2, ensure_ascii=False), encoding="utf-8")
    store = SessionStore(tmp_path / "sessions")
    s = store.import_legacy(legacy)
    assert store.load("20260430_221155") is s
    md, js = store.export(s)
    assert md.read_text(encoding="utf-8").startswith("# 회의록 20260430_221155")
    assert json.loads(js.read_text(encoding="utf-8"))["segments"][0]["id"] == "s1"
    assert store.list()[0]["id"] == "20260430_221155"
