"""FastAPI server for the lecture recorder. Run: python server.py"""
from __future__ import annotations

import asyncio
import logging
from pathlib import Path

from fastapi import FastAPI, File, Form, HTTPException, UploadFile
from fastapi.responses import FileResponse, HTMLResponse, PlainTextResponse
from pydantic import BaseModel

from lecture.config import Settings
from lecture.llm import build_llm
from lecture.pipeline import Pipeline
from lecture.render import render_session_md
from lecture.store import SessionStore
from lecture.stt import build_stt

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")
HERE = Path(__file__).resolve().parent


# Request bodies live at module level: with `from __future__ import annotations`
# FastAPI resolves type hints against module globals, not the closure.
class NewSession(BaseModel):
    title: str = ""
    src_lang: str | None = None
    tgt_lang: str | None = None


class TextIn(BaseModel):
    text: str
    start: float | None = None
    end: float | None = None


def create_app(settings: Settings | None = None, pipeline: Pipeline | None = None) -> FastAPI:
    settings = settings or Settings()
    if pipeline is None:
        pipeline = Pipeline(settings, SessionStore(settings.sessions_dir), build_stt(settings), build_llm(settings))
    app = FastAPI(title="Lecture Recorder")
    app.state.pipeline = pipeline
    app.state.settings = settings

    @app.get("/", response_class=HTMLResponse)
    def index() -> str:
        return (HERE / "static" / "index.html").read_text(encoding="utf-8")

    @app.get("/api/config")
    def config() -> dict:
        return {
            "stt_provider": pipeline.stt.name,
            "llm": type(pipeline.llm).__name__,
            "model": settings.llm_model,
            "src_lang": settings.src_lang,
            "tgt_lang": settings.tgt_lang,
        }

    @app.get("/api/sessions")
    def list_sessions() -> list[dict]:
        return pipeline.store.list()

    @app.post("/api/sessions")
    def new_session(body: NewSession) -> dict:
        s = pipeline.create_session(body.title, body.src_lang, body.tgt_lang)
        return s.to_dict()

    @app.get("/api/sessions/{sid}")
    def get_session(sid: str) -> dict:
        return _load(sid).to_dict()

    @app.get("/api/sessions/{sid}/segments")
    def segments(sid: str, since: int = 0) -> dict:
        s = _load(sid)
        return {"total": len(s.segments), "segments": [x.to_dict() for x in s.segments[since:]]}

    @app.post("/api/sessions/{sid}/chunk")
    async def chunk(
        sid: str, file: UploadFile = File(...), offset: float | None = Form(None), archive: bool = Form(False)
    ) -> dict:
        _load(sid)
        data = await file.read()
        if not data:
            raise HTTPException(400, "empty chunk")
        ext = (Path(file.filename or "chunk.webm").suffix or ".webm").lstrip(".")
        try:
            segs = await asyncio.to_thread(pipeline.ingest_audio, sid, data, ext, offset, not archive)
        except RuntimeError as e:
            raise HTTPException(502, str(e))
        return {"added": [x.to_dict() for x in segs]}

    @app.post("/api/sessions/{sid}/text")
    async def text(sid: str, body: TextIn) -> dict:
        _load(sid)
        segs = await asyncio.to_thread(pipeline.ingest_text, sid, body.text, body.start, body.end)
        return {"added": [x.to_dict() for x in segs]}

    @app.post("/api/sessions/{sid}/predict")
    async def predict(sid: str) -> dict:
        _load(sid)
        try:
            p = await asyncio.to_thread(pipeline.predict, sid)
        except ValueError as e:
            raise HTTPException(400, str(e))
        return p.to_dict()

    @app.post("/api/sessions/{sid}/summary")
    async def summary(sid: str) -> dict:
        _load(sid)
        try:
            md = await asyncio.to_thread(pipeline.summarize, sid)
        except ValueError as e:
            raise HTTPException(400, str(e))
        return {"summary_md": md}

    @app.get("/api/sessions/{sid}/export.md", response_class=PlainTextResponse)
    def export_md(sid: str) -> str:
        return render_session_md(_load(sid))

    @app.get("/api/sessions/{sid}/export.json")
    def export_json(sid: str) -> FileResponse:
        _md, js = pipeline.export(sid)
        return FileResponse(js, media_type="application/json", filename=js.name)

    def _load(sid: str):
        try:
            return pipeline.store.load(sid)
        except KeyError:
            raise HTTPException(404, f"session {sid} not found")

    return app


app = create_app()

if __name__ == "__main__":
    import uvicorn

    s = Settings()
    uvicorn.run("server:app", host=s.host, port=s.port, reload=False)
