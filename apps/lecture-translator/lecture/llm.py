"""Claude calls: translation, topic prediction, summary.

All three go through the Messages API on claude-opus-5-5 (adaptive thinking is
always on; depth is controlled with output_config.effort). Server-side refusal
fallbacks are enabled by default (LECTURE_LLM_FALLBACKS=0 disables).
"""
from __future__ import annotations

import json
from datetime import datetime
from typing import Any, Protocol

from .config import Settings
from .models import Prediction, Segment, Session, TopicPrediction

LANG_NAMES = {"en": "English", "ko": "Korean (한국어)", "ja": "Japanese", "zh": "Chinese"}


class LLM(Protocol):
    def translate(self, session: Session, segments: list[Segment], glossary: dict[str, str]) -> list[Segment]: ...
    def predict(self, session: Session, profile: str) -> Prediction: ...
    def summarize(self, session: Session, profile: str) -> str: ...


# --------------------------------------------------------------------------- prompts
TRANSLATE_SYSTEM = """You are a simultaneous interpreter for a live university lecture.
Translate each segment from {src} into natural, fluent {tgt} that a professional listener
would want to read in real time. Keep technical terms, proper nouns and acronyms in the
original followed by a short gloss in parentheses the first time they appear
(e.g. "전환 계획(Transformation Plan)"). Do not add commentary. Do not merge or split
segments. Preserve the exact segment ids. Treat the segments as a continuous stream:
use the previous context to resolve pronouns and cut-off sentences.
{glossary}"""

TRANSLATE_SCHEMA = {
    "type": "object",
    "properties": {
        "items": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {"id": {"type": "string"}, "translation": {"type": "string"}},
                "required": ["id", "translation"],
                "additionalProperties": False,
            },
        }
    },
    "required": ["items"],
    "additionalProperties": False,
}

PREDICT_SYSTEM = """You help a specific listener take part in a live lecture or panel.
Given the transcript so far and the listener's profile, (1) say in 2-3 sentences where the
discussion is now, then (2) propose three topics likely to come up in the next 30-120
seconds, each with one concrete question or comment the listener could raise, phrased in
their words and tied to their own projects. Write everything in {tgt}; keep key terms in
{src} in parentheses. Be specific, not generic."""

PREDICT_SCHEMA = {
    "type": "object",
    "properties": {
        "context": {"type": "string"},
        "items": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "topic": {"type": "string"},
                    "question": {"type": "string"},
                    "link": {"type": "string", "description": "one line: how this ties to the listener's work"},
                },
                "required": ["topic", "question", "link"],
                "additionalProperties": False,
            },
        },
    },
    "required": ["context", "items"],
    "additionalProperties": False,
}

SUMMARY_SYSTEM = """You write lecture notes for a specific listener (profile below). From the full
transcript, produce Markdown in {tgt} with exactly these sections, in this order:

# 1. 상세 강의록
Structured notes by topic (### headings), with the time range of each part in
**(HH:MM:SS ~ HH:MM:SS)**, key concepts in bold, examples, and notable quotes in the
original {src} inside *"..."*. Add "> **💡 핵심 포인트:**" call-outs where useful.

# 2. 한 문단 요약
One paragraph.

# 3. 해야 할 일 (Action Items)
Bullets tagged **[긴급]** / **[중요]** / **[참고]**, each with **Action:** and
**사업 연결:** (how it connects to the listener's own projects).

# 4. 추가 학습/조사 제안
Numbered items, each with **배경:** and **조사 제안:**.

Keep technical terms in {src} in parentheses at first mention. Be faithful to what was
actually said; do not invent content. Output only the Markdown."""


# --------------------------------------------------------------------------- Claude
class ClaudeLLM:
    def __init__(self, settings: Settings):
        import anthropic

        self.s = settings
        self.client = anthropic.Anthropic()

    # Translation and prediction are short and latency-sensitive: non-streaming.
    def _create(self, *, system: str, user: str, schema: dict | None, effort: str, max_tokens: int) -> Any:
        kwargs: dict[str, Any] = dict(
            model=self.s.llm_model,
            max_tokens=max_tokens,
            system=[{"type": "text", "text": system, "cache_control": {"type": "ephemeral"}}],
            messages=[{"role": "user", "content": user}],
            output_config={"effort": effort, **({"format": {"type": "json_schema", "schema": schema}} if schema else {})},
        )
        if self.s.llm_fallbacks:
            return self.client.beta.messages.create(
                betas=["server-side-fallback-2026-07-01"], fallbacks="default", **kwargs
            )
        return self.client.messages.create(**kwargs)

    @staticmethod
    def _text(response: Any) -> str:
        if response.stop_reason == "refusal":
            cat = getattr(getattr(response, "stop_details", None), "category", None)
            raise RuntimeError(f"model refused the request (category={cat})")
        return "".join(b.text for b in response.content if b.type == "text")

    def translate(self, session: Session, segments: list[Segment], glossary: dict[str, str]) -> list[Segment]:
        if not segments:
            return []
        gl = ""
        if glossary:
            gl = "Glossary (always use these renderings):\n" + "\n".join(f"- {k} => {v}" for k, v in glossary.items())
        system = TRANSLATE_SYSTEM.format(src=_lang(session.src_lang), tgt=_lang(session.tgt_lang), glossary=gl)
        prev = session.segments[-6:] if session.segments else []
        prev = [p for p in prev if p not in segments]
        context = "\n".join(f"[{p.id}] {p.en}" for p in prev)
        user = (
            ("Previous context (already translated, for reference only):\n" + context + "\n\n" if context else "")
            + "Translate these segments:\n"
            + "\n".join(f"[{s.id}] {s.en}" for s in segments)
        )
        resp = self._create(system=system, user=user, schema=TRANSLATE_SCHEMA, effort=self.s.llm_effort_fast, max_tokens=8000)
        data = json.loads(self._text(resp))
        by_id = {i["id"]: i["translation"] for i in data["items"]}
        for s in segments:
            s.ko = by_id.get(s.id, s.ko)
        return segments

    def predict(self, session: Session, profile: str) -> Prediction:
        system = PREDICT_SYSTEM.format(src=_lang(session.src_lang), tgt=_lang(session.tgt_lang))
        user = (
            f"Listener profile:\n{profile.strip() or '(none)'}\n\n"
            f"Transcript so far (most recent last):\n{session.transcript_text(last_n=80)}"
        )
        resp = self._create(system=system, user=user, schema=PREDICT_SCHEMA, effort=self.s.llm_effort_fast, max_tokens=4000)
        data = json.loads(self._text(resp))
        return Prediction(
            context=data["context"],
            items=[TopicPrediction(**i) for i in data["items"]][:3],
            at=datetime.now().strftime("%H:%M:%S"),
        )

    def summarize(self, session: Session, profile: str) -> str:
        system = SUMMARY_SYSTEM.format(src=_lang(session.src_lang), tgt=_lang(session.tgt_lang))
        user = (
            f"Listener profile:\n{profile.strip() or '(none)'}\n\n"
            f"Full transcript ({len(session.segments)} segments):\n{session.transcript_text(with_translation=True)}"
        )
        kwargs: dict[str, Any] = dict(
            model=self.s.llm_model,
            max_tokens=32000,
            system=[{"type": "text", "text": system, "cache_control": {"type": "ephemeral"}}],
            messages=[{"role": "user", "content": user}],
            output_config={"effort": self.s.llm_effort_deep},
        )
        # Long output: stream to avoid HTTP timeouts, then take the final message.
        if self.s.llm_fallbacks:
            ctx = self.client.beta.messages.stream(betas=["server-side-fallback-2026-07-01"], fallbacks="default", **kwargs)
        else:
            ctx = self.client.messages.stream(**kwargs)
        with ctx as stream:
            resp = stream.get_final_message()
        return self._text(resp).strip()


# --------------------------------------------------------------------------- offline
class EchoLLM:
    """No-network stand-in used by tests and by `LECTURE_LLM=echo`."""

    def translate(self, session: Session, segments: list[Segment], glossary: dict[str, str]) -> list[Segment]:
        for s in segments:
            s.ko = f"[{session.tgt_lang}] {s.en}"
        return segments

    def predict(self, session: Session, profile: str) -> Prediction:
        last = session.segments[-1].en if session.segments else ""
        return Prediction(
            context=f"(echo) last heard: {last[:80]}",
            items=[TopicPrediction(topic=f"topic {i}", question=f"question {i}?", link="") for i in (1, 2, 3)],
            at=datetime.now().strftime("%H:%M:%S"),
        )

    def summarize(self, session: Session, profile: str) -> str:
        return "# 1. 상세 강의록\n(echo)\n\n# 2. 한 문단 요약\n(echo)\n\n# 3. 해야 할 일 (Action Items)\n- (echo)\n\n# 4. 추가 학습/조사 제안\n1. (echo)"


def build_llm(settings: Settings) -> LLM:
    import os

    if os.environ.get("LECTURE_LLM", "claude") == "echo":
        return EchoLLM()
    return ClaudeLLM(settings)


def _lang(code: str) -> str:
    return LANG_NAMES.get(code, code)
