"""Orchestration: audio chunk -> STT -> translate -> store; prediction; summary."""
from __future__ import annotations

import logging
import threading
from datetime import datetime
from pathlib import Path

from .config import Settings
from .llm import LLM
from .models import Prediction, Segment, Session
from .store import SessionStore
from .stt import STTProvider, Utterance

log = logging.getLogger("lecture")


class Pipeline:
    def __init__(self, settings: Settings, store: SessionStore, stt: STTProvider, llm: LLM):
        self.settings = settings
        self.store = store
        self.stt = stt
        self.llm = llm
        self._locks: dict[str, threading.Lock] = {}
        self._glossary = settings.glossary()
        self._profile = settings.profile_text()

    def _lock(self, session_id: str) -> threading.Lock:
        return self._locks.setdefault(session_id, threading.Lock())

    # ----- sessions ----------------------------------------------------------
    def create_session(self, title: str = "", src_lang: str | None = None, tgt_lang: str | None = None) -> Session:
        s = Session.new(
            title=title,
            src_lang=src_lang or self.settings.src_lang,
            tgt_lang=tgt_lang or self.settings.tgt_lang,
        )
        self.store.save(s)
        return s

    # ----- ingestion ---------------------------------------------------------
    def ingest_audio(
        self, session_id: str, data: bytes, ext: str, chunk_offset: float | None = None, transcribe: bool = True
    ) -> list[Segment]:
        """Store one self-contained audio blob, transcribe it (unless archive-only) and translate."""
        with self._lock(session_id):
            session = self.store.load(session_id)
            session.chunk_count += 1
            path = self.store.audio_path(session_id, session.chunk_count, ext)
            path.write_bytes(data)
            self.store.save(session)
        if not transcribe:
            return []
        try:
            utts = self.stt.transcribe(path, session.src_lang)
        except Exception as e:  # keep the audio; surface the error to the UI
            log.exception("STT failed for %s", path)
            raise RuntimeError(f"STT failed: {e}") from e
        return self._add_utterances(session_id, utts, chunk_offset)

    def ingest_text(self, session_id: str, text: str, start: float | None = None, end: float | None = None) -> list[Segment]:
        """Browser speech-recognition path: text is already transcribed."""
        text = text.strip()
        if not text:
            return []
        return self._add_utterances(session_id, [Utterance(text, start, end)], None)

    def _add_utterances(self, session_id: str, utts: list[Utterance], offset: float | None) -> list[Segment]:
        utts = [u for u in utts if u.text.strip()]
        if not utts:
            return []
        with self._lock(session_id):
            session = self.store.load(session_id)
            now = datetime.now().strftime("%H:%M:%S")
            segs = []
            for u in utts:
                start = (offset or 0) + u.start if (u.start is not None and offset is not None) else u.start
                end = (offset or 0) + u.end if (u.end is not None and offset is not None) else u.end
                segs.append(Segment(id=session.next_segment_id(), en=u.text.strip(), t=now, start=start, end=end))
                session.segments.append(segs[-1])
            self.store.save(session)
        try:
            self.llm.translate(session, segs, self._glossary)
        except Exception as e:
            log.exception("translation failed")
            for s in segs:
                s.ko = s.ko or f"(번역 실패: {e})"
        with self._lock(session_id):
            self.store.save(session)
        return segs

    # ----- analysis ----------------------------------------------------------
    def predict(self, session_id: str) -> Prediction:
        session = self.store.load(session_id)
        if not session.segments:
            raise ValueError("no transcript yet")
        p = self.llm.predict(session, self._profile)
        with self._lock(session_id):
            session.prediction = p
            self.store.save(session)
        return p

    def summarize(self, session_id: str) -> str:
        session = self.store.load(session_id)
        if not session.segments:
            raise ValueError("no transcript yet")
        md = self.llm.summarize(session, self._profile)
        with self._lock(session_id):
            session.summary_md = md
            self.store.save(session)
            self.store.export(session)
        return md

    def export(self, session_id: str) -> tuple[Path, Path]:
        return self.store.export(self.store.load(session_id))
