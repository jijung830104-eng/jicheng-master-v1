from __future__ import annotations

import os
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def _env(name: str, default: str = "") -> str:
    return os.environ.get(f"LECTURE_{name}", default)


@dataclass
class Settings:
    sessions_dir: Path = field(default_factory=lambda: Path(_env("SESSIONS_DIR", str(ROOT / "sessions"))))
    profile_path: Path = field(default_factory=lambda: Path(_env("PROFILE", str(ROOT / "profile.md"))))
    glossary_path: Path = field(default_factory=lambda: Path(_env("GLOSSARY", str(ROOT / "glossary.json"))))

    # Speech-to-text. "openai" = any OpenAI-compatible /audio/transcriptions endpoint
    # (OpenAI, speaches, faster-whisper-server...). "faster_whisper" = local model.
    # "none" = browser Web Speech API only (text arrives from the client).
    stt_provider: str = field(default_factory=lambda: _env("STT_PROVIDER", "openai"))
    stt_base_url: str = field(default_factory=lambda: _env("STT_BASE_URL", "https://api.openai.com/v1"))
    stt_api_key: str = field(default_factory=lambda: _env("STT_API_KEY", os.environ.get("OPENAI_API_KEY", "")))
    stt_model: str = field(default_factory=lambda: _env("STT_MODEL", "whisper-1"))
    faster_whisper_model: str = field(default_factory=lambda: _env("FASTER_WHISPER_MODEL", "large-v3"))
    faster_whisper_device: str = field(default_factory=lambda: _env("FASTER_WHISPER_DEVICE", "auto"))

    # Claude. Credentials come from ANTHROPIC_API_KEY / `ant auth login` via the SDK.
    llm_model: str = field(default_factory=lambda: _env("LLM_MODEL", "claude-opus-5-5"))
    llm_effort_fast: str = field(default_factory=lambda: _env("LLM_EFFORT_FAST", "low"))
    llm_effort_deep: str = field(default_factory=lambda: _env("LLM_EFFORT_DEEP", "high"))
    llm_fallbacks: bool = field(default_factory=lambda: _env("LLM_FALLBACKS", "1") != "0")

    src_lang: str = field(default_factory=lambda: _env("SRC_LANG", "en"))
    tgt_lang: str = field(default_factory=lambda: _env("TGT_LANG", "ko"))

    host: str = field(default_factory=lambda: _env("HOST", "127.0.0.1"))
    port: int = field(default_factory=lambda: int(_env("PORT", "8765")))

    def profile_text(self) -> str:
        if self.profile_path.exists():
            return self.profile_path.read_text(encoding="utf-8")
        example = self.profile_path.with_name("profile.example.md")
        return example.read_text(encoding="utf-8") if example.exists() else ""

    def glossary(self) -> dict[str, str]:
        import json

        if self.glossary_path.exists():
            data = json.loads(self.glossary_path.read_text(encoding="utf-8"))
            return {str(k): str(v) for k, v in data.items()}
        return {}
