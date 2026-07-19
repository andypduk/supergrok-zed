from httpx import ASGITransport, AsyncClient

from supergrok_zed.app import create_app
from supergrok_zed.config import Settings
from supergrok_zed.models import resolve_model, list_models


def test_resolve_alias():
    s = Settings(aliases={"supergrok": "grok-4.5"}, default_model="grok-4.5")
    model_in, model_out = resolve_model("supergrok", s)
    assert model_in == "supergrok"
    assert model_out == "grok-4.5"


def test_resolve_unknown_passthrough():
    s = Settings()
    model_in, model_out = resolve_model("custom-model", s)
    assert model_in == "custom-model"
    assert model_out == "custom-model"


def test_resolve_default_when_missing():
    s = Settings(default_model="grok-4.5")
    model_in, model_out = resolve_model(None, s)
    assert model_in == ""
    assert model_out == "grok-4.5"
    model_in, model_out = resolve_model("", s)
    assert model_out == "grok-4.5"


def test_list_models_includes_aliases():
    s = Settings(aliases={"supergrok": "grok-4.5", "grok": "grok-4.5"})
    payload = list_models(s)
    ids = {m["id"] for m in payload["data"]}
    assert "supergrok" in ids
    assert "grok" in ids
    assert "grok-4.5" in ids


async def test_v1_models_endpoint():
    app = create_app(Settings())
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        r = await client.get("/v1/models")
    assert r.status_code == 200
    body = r.json()
    assert body["object"] == "list"
    assert any(m["id"] == "supergrok" for m in body["data"])
