"""On-disk session store: sessions/<id>/session.json + audio chunks + exports."""
from __future__ import annotations

import json
import threading
from pathlib import Path

from .models import Session
from .render import render_session_md


class SessionStore:
    def __init__(self, root: Path):
        self.root = Path(root)
        self.root.mkdir(parents=True, exist_ok=True)
        self._lock = threading.RLock()
        self._cache: dict[str, Session] = {}

    def dir(self, session_id: str) -> Path:
        d = self.root / session_id
        d.mkdir(parents=True, exist_ok=True)
        (d / "audio").mkdir(exist_ok=True)
        return d

    def save(self, session: Session) -> None:
        with self._lock:
            d = self.dir(session.id)
            tmp = d / "session.json.tmp"
            tmp.write_text(json.dumps(session.to_dict(), ensure_ascii=False, indent=1), encoding="utf-8")
            tmp.replace(d / "session.json")
            self._cache[session.id] = session

    def export(self, session: Session) -> tuple[Path, Path]:
        """Write the legacy-compatible <id>.md and <id>.json next to session.json."""
        with self._lock:
            d = self.dir(session.id)
            md = d / f"{session.id}.md"
            js = d / f"{session.id}.json"
            md.write_text(render_session_md(session), encoding="utf-8")
            js.write_text(session.to_legacy_json(), encoding="utf-8")
            return md, js

    def load(self, session_id: str) -> Session:
        with self._lock:
            if session_id in self._cache:
                return self._cache[session_id]
            p = self.root / session_id / "session.json"
            if not p.exists():
                raise KeyError(session_id)
            s = Session.from_dict(json.loads(p.read_text(encoding="utf-8")), session_id)
            self._cache[session_id] = s
            return s

    def import_legacy(self, path: Path) -> Session:
        """Import a .json written by the original app (v1 list or v2 dict)."""
        path = Path(path)
        s = Session.from_dict(json.loads(path.read_text(encoding="utf-8")), path.stem)
        self.save(s)
        return s

    def list(self) -> list[dict]:
        out = []
        for p in sorted(self.root.glob("*/session.json"), reverse=True):
            try:
                s = self.load(p.parent.name)
            except Exception:
                continue
            out.append(
                {
                    "id": s.id,
                    "title": s.title,
                    "created_at": s.created_at,
                    "segments": len(s.segments),
                    "has_summary": bool(s.summary_md),
                }
            )
        return out

    def audio_path(self, session_id: str, index: int, ext: str) -> Path:
        return self.dir(session_id) / "audio" / f"{index:04d}.{ext}"
