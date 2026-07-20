import os
from pathlib import Path

from supergrok_zed.config import load_settings, Settings


def test_defaults_without_file(tmp_path, monkeypatch):
    monkeypatch.delenv("SUPERGROK_ZED_PORT", raising=False)
    monkeypatch.delenv("SUPERGROK_ZED_HOST", raising=False)
    monkeypatch.delenv("XAI_API_KEY", raising=False)
    s = load_settings(config_path=tmp_path / "missing.toml", environ={})
    assert s.host == "127.0.0.1"
    assert s.port == 8787
    assert s.default_model == "grok-4.5"
    assert s.upstream == "https://api.x.ai/v1"
    assert s.max_retries == 2
    assert s.api_key is None
    assert s.auth_mode == "api_key"
    assert s.aliases["supergrok"] == "grok-4.5"


def test_config_env_override(tmp_path, monkeypatch):
    cfg = tmp_path / "config.toml"
    cfg.write_text(
        'host = "127.0.0.1"\nport = 8787\ndefault_model = "grok-4.5"\n',
        encoding="utf-8",
    )
    environ = {
        "SUPERGROK_ZED_PORT": "9999",
        "SUPERGROK_ZED_DEFAULT_MODEL": "grok-custom",
        "XAI_API_KEY": "test-key",
    }
    s = load_settings(config_path=cfg, environ=environ)
    assert s.port == 9999
    assert s.default_model == "grok-custom"
    assert s.api_key == "test-key"


def test_toml_aliases(tmp_path):
    cfg = tmp_path / "config.toml"
    cfg.write_text(
        'default_model = "grok-4.5"\n\n[aliases]\nsupergrok = "grok-4.5"\nfast = "grok-fast"\n',
        encoding="utf-8",
    )
    s = load_settings(config_path=cfg, environ={})
    assert s.aliases["fast"] == "grok-fast"
