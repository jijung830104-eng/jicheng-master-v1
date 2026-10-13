"""Speech-to-text providers. Each returns a list of (text, start, end) tuples."""
from __future__ import annotations

import json
import subprocess
from dataclasses import dataclass
from pathlib import Path
from typing import Protocol

from .config import Settings


@dataclass
class Utterance:
    text: str
    start: float | None = None
    end: float | None = None


class STTProvider(Protocol):
    name: str

    def transcribe(self, audio_path: Path, language: str) -> list[Utterance]: ...


def to_wav16k(src: Path) -> Path:
    """Normalise any browser blob (webm/opus, mp4/aac, ...) to 16 kHz mono WAV with ffmpeg."""
    dst = src.with_suffix(".wav")
    if dst.exists():
        return dst
    subprocess.run(
        ["ffmpeg", "-y", "-loglevel", "error", "-i", str(src), "-ac", "1", "-ar", "16000", str(dst)],
        check=True,
    )
    return dst


class OpenAICompatibleSTT:
    """POST /audio/transcriptions - OpenAI Whisper API or any compatible local server."""

    name = "openai"

    def __init__(self, base_url: str, api_key: str, model: str):
        self.base_url = base_url.rstrip("/")
        self.api_key = api_key
        self.model = model

    def transcribe(self, audio_path: Path, language: str) -> list[Utterance]:
        try:
            import httpx2 as httpx  # ships with the anthropic SDK
        except ImportError:  # pragma: no cover
            import httpx  # type: ignore

        headers = {"Authorization": f"Bearer {self.api_key}"} if self.api_key else {}
        with open(audio_path, "rb") as f:
            files = {"file": (audio_path.name, f, _mime(audio_path))}
            data = {
                "model": self.model,
                "language": language,
                "response_format": "verbose_json",
                "timestamp_granularities[]": "segment",
            }
            with httpx.Client(timeout=120.0) as client:
                r = client.post(f"{self.base_url}/audio/transcriptions", headers=headers, files=files, data=data)
        r.raise_for_status()
        body = r.json()
        segs = body.get("segments") or []
        if segs:
            return [Utterance(s["text"].strip(), s.get("start"), s.get("end")) for s in segs if s.get("text", "").strip()]
        text = (body.get("text") or "").strip()
        return [Utterance(text)] if text else []


class FasterWhisperSTT:
    """Local faster-whisper (pip install faster-whisper). GPU if available."""

    name = "faster_whisper"

    def __init__(self, model: str, device: str = "auto"):
        from faster_whisper import WhisperModel  # type: ignore

        compute = "float16" if device in ("cuda", "auto") else "int8"
        try:
            self._model = WhisperModel(model, device=device, compute_type=compute)
        except Exception:
            self._model = WhisperModel(model, device="cpu", compute_type="int8")

    def transcribe(self, audio_path: Path, language: str) -> list[Utterance]:
        wav = to_wav16k(audio_path)
        segments, _info = self._model.transcribe(str(wav), language=language, vad_filter=True)
        return [Utterance(s.text.strip(), s.start, s.end) for s in segments if s.text.strip()]


class NoSTT:
    """Browser Web Speech API mode: audio is stored but never transcribed server-side."""

    name = "none"

    def transcribe(self, audio_path: Path, language: str) -> list[Utterance]:
        return []


def build_stt(settings: Settings) -> STTProvider:
    p = settings.stt_provider
    if p == "openai":
        return OpenAICompatibleSTT(settings.stt_base_url, settings.stt_api_key, settings.stt_model)
    if p == "faster_whisper":
        return FasterWhisperSTT(settings.faster_whisper_model, settings.faster_whisper_device)
    if p == "none":
        return NoSTT()
    raise ValueError(f"unknown LECTURE_STT_PROVIDER={p!r}")


def _mime(p: Path) -> str:
    return {
        ".webm": "audio/webm",
        ".ogg": "audio/ogg",
        ".mp4": "audio/mp4",
        ".m4a": "audio/mp4",
        ".wav": "audio/wav",
        ".mp3": "audio/mpeg",
    }.get(p.suffix.lower(), "application/octet-stream")


def dumps(utts: list[Utterance]) -> str:
    return json.dumps([u.__dict__ for u in utts], ensure_ascii=False)
