from __future__ import annotations

from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse

from supergrok_zed.config import Settings, load_settings
from supergrok_zed.models import list_models
from supergrok_zed.proxy import proxy_chat_completions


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

    @app.post("/v1/chat/completions")
    async def chat_completions(request: Request):
        try:
            body = await request.json()
        except Exception:
            return JSONResponse(
                status_code=400,
                content={
                    "error": {
                        "message": "Invalid JSON body",
                        "type": "invalid_request_error",
                    }
                },
            )
        if not isinstance(body, dict):
            return JSONResponse(
                status_code=400,
                content={
                    "error": {
                        "message": "JSON body must be an object",
                        "type": "invalid_request_error",
                    }
                },
            )
        return await proxy_chat_completions(settings, body)

    return app
