from __future__ import annotations

import json
from dataclasses import asdict, dataclass, field
from datetime import datetime
from typing import Any, Iterable


@dataclass
class Segment:
    """One transcribed utterance.

    Field names mirror the original recorder's JSON so old files load unchanged:
    `id`, `en` (source text), `ko` (translation), `t` (wall clock HH:MM:SS),
    `speaker`. `start`/`end` are seconds from the session start.
    """

    id: str
    en: str
    ko: str = ""
    t: str = ""
    speaker: str | None = None
    start: float | None = None
    end: float | None = None

    @property
    def text(self) -> str:  # legacy v1 alias
        return self.en

    def to_dict(self) -> dict[str, Any]:
        d = asdict(self)
        d["text"] = self.en
        return d


@dataclass
class TopicPrediction:
    topic: str
    question: str
    link: str = ""


@dataclass
class Prediction:
    context: str
    items: list[TopicPrediction]
    at: str = ""

    def to_dict(self) -> dict[str, Any]:
        return {"context": self.context, "at": self.at, "items": [asdict(i) for i in self.items]}


@dataclass
class Session:
    id: str  # YYYYMMDD_HHMMSS, same naming as the legacy files
    title: str = ""
    src_lang: str = "en"
    tgt_lang: str = "ko"
    segments: list[Segment] = field(default_factory=list)
    summary_md: str = ""
    prediction: Prediction | None = None
    created_at: str = ""
    chunk_count: int = 0

    @classmethod
    def new(cls, now: datetime | None = None, **kw: Any) -> "Session":
        now = now or datetime.now()
        return cls(id=now.strftime("%Y%m%d_%H%M%S"), created_at=now.isoformat(timespec="seconds"), **kw)

    def next_segment_id(self) -> str:
        return f"s{len(self.segments) + 1}"

    def add_segments(self, segs: Iterable[Segment]) -> list[Segment]:
        added = []
        for s in segs:
            if not s.id:
                s.id = self.next_segment_id()
            self.segments.append(s)
            added.append(s)
        return added

    def transcript_text(self, last_n: int | None = None, with_translation: bool = False) -> str:
        segs = self.segments[-last_n:] if last_n else self.segments
        lines = []
        for s in segs:
            line = f"[{s.t}] {s.en}" if s.t else s.en
            if with_translation and s.ko:
                line += f"\n    KO: {s.ko}"
            lines.append(line)
        return "\n".join(lines)

    # ----- persistence -------------------------------------------------
    def to_dict(self) -> dict[str, Any]:
        return {
            "version": 3,
            "id": self.id,
            "title": self.title,
            "src_lang": self.src_lang,
            "tgt_lang": self.tgt_lang,
            "created_at": self.created_at,
            "chunk_count": self.chunk_count,
            "summary_md": self.summary_md,
            "prediction": self.prediction.to_dict() if self.prediction else None,
            "segments": [s.to_dict() for s in self.segments],
        }

    def to_legacy_json(self) -> str:
        """The exact shape the original app wrote: {summary_md, segments[id,en,ko,t,speaker]}."""
        data = {
            "summary_md": self.summary_md,
            "segments": [
                {"id": s.id, "en": s.en, "ko": s.ko, "t": s.t, "speaker": s.speaker} for s in self.segments
            ],
        }
        return json.dumps(data, ensure_ascii=False, indent=2)

    @classmethod
    def from_dict(cls, data: Any, session_id: str = "") -> "Session":
        """Load v3 (ours), v2 ({summary_md, segments}) or v1 (bare list) JSON."""
        if isinstance(data, list):  # v1
            s = cls(id=session_id or "imported")
            s.add_segments(_segment_from_dict(d) for d in data)
            return s
        if not isinstance(data, dict):
            raise ValueError("unrecognised session JSON")
        s = cls(
            id=data.get("id") or session_id or "imported",
            title=data.get("title", ""),
            src_lang=data.get("src_lang", "en"),
            tgt_lang=data.get("tgt_lang", "ko"),
            created_at=data.get("created_at", ""),
            chunk_count=int(data.get("chunk_count", 0)),
            summary_md=data.get("summary_md", "") or "",
        )
        s.add_segments(_segment_from_dict(d) for d in data.get("segments", []))
        p = data.get("prediction")
        if p:
            s.prediction = Prediction(
                context=p.get("context", ""),
                at=p.get("at", ""),
                items=[TopicPrediction(**i) for i in p.get("items", [])],
            )
        return s


def _segment_from_dict(d: dict[str, Any]) -> Segment:
    en = d.get("en")
    if en is None:
        en = d.get("text", "")
    return Segment(
        id=str(d.get("id", "")),
        en=en or "",
        ko=d.get("ko", "") or "",
        t=d.get("t", "") or "",
        speaker=d.get("speaker"),
        start=d.get("start"),
        end=d.get("end"),
    )
