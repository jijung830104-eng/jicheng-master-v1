"""Markdown rendering. Output matches the original recorder's 회의록 files."""
from __future__ import annotations

from .models import Prediction, Session


def render_prediction_md(p: Prediction) -> str:
    lines = ["## 토픽 예측 가이드", "", p.context.strip(), ""]
    for i, item in enumerate(p.items, 1):
        lines.append(f"{i}. **{item.topic}**")
        lines.append(f'   — *"{item.question}"*')
        if item.link:
            lines.append(f"   *({item.link})*")
    return "\n".join(lines).rstrip() + "\n"


def render_transcript_md(session: Session) -> str:
    lines = ["## 원문 transcript", ""]
    for s in session.segments:
        lines.append(f"**[{s.t}]**")
        lines.append(f"- {session.src_lang.upper()}: {s.en}")
        if s.ko:
            lines.append(f"- {session.tgt_lang.upper()}: {s.ko}")
        lines.append("")
    return "\n".join(lines).rstrip() + "\n"


def render_session_md(session: Session) -> str:
    parts = [f"# 회의록 {session.id}", ""]
    if session.title:
        parts += [f"_{session.title}_", ""]
    parts += ["## 요약·강의록 (AI 생성)", ""]
    if session.prediction and "토픽 예측" not in session.summary_md:
        parts += [render_prediction_md(session.prediction), "---", ""]
    parts += [session.summary_md.strip() or "_(요약 미생성)_", "", "---", "", render_transcript_md(session)]
    return "\n".join(parts)
