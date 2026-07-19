from __future__ import annotations

import time

from supergrok_zed.config import KNOWN_MODELS, Settings


def resolve_model(model: str | None, settings: Settings) -> tuple[str, str]:
    raw = (model or "").strip()
    model_in = raw
    if not raw:
        return "", settings.default_model
    if raw in settings.aliases:
        return model_in, settings.aliases[raw]
    return model_in, raw


def list_models(settings: Settings) -> dict:
    ids: list[str] = []
    seen: set[str] = set()

    def add(model_id: str) -> None:
        if model_id and model_id not in seen:
            seen.add(model_id)
            ids.append(model_id)

    for alias in settings.aliases:
        add(alias)
    add(settings.default_model)
    for target in settings.aliases.values():
        add(target)
    for known in KNOWN_MODELS:
        add(known)

    created = int(time.time())
    return {
        "object": "list",
        "data": [
            {
                "id": mid,
                "object": "model",
                "created": created,
                "owned_by": "xai",
            }
            for mid in ids
        ],
    }
