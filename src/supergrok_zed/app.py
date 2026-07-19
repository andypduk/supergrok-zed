from __future__ import annotations

from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse

from supergrok_zed.config import Settings, load_settings
from supergrok_zed.models import list_models


def create_app(settings: Settings | None = None) -> FastAPI:
    settings = settings or load_settings()
    app = FastAPI(title="SuperGrok Zed Connector", version="0.1.0")
    app.state.settings = settings

    @app.get("/healthz")
    async def healthz() -> dict[str, str]:
        return {"status": "ok"}

    @app.get("/v1/models")
    async def v1_models() -> dict:
        return list_models(settings)

    return app
