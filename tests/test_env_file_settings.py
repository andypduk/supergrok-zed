from pathlib import Path

import pytest

from supergrok_zed.config import load_settings


def test_loads_api_key_from_env_file(tmp_path: Path, monkeypatch):
    cfg = tmp_path / "config.toml"
    cfg.write_text('auth_mode = "api_key"\n', encoding="utf-8")
    env_file = tmp_path / "env"
    env_file.write_text("XAI_API_KEY='from-file'\n", encoding="utf-8")
    monkeypatch.setenv("SUPERGROK_ZED_ENV", str(env_file))
    s = load_settings(config_path=cfg, environ={"SUPERGROK_ZED_ENV": str(env_file)})
    assert s.api_key == "from-file"


def test_process_env_wins_over_env_file(tmp_path: Path):
    cfg = tmp_path / "config.toml"
    cfg.write_text('auth_mode = "api_key"\n', encoding="utf-8")
    env_file = tmp_path / "env"
    env_file.write_text("XAI_API_KEY='from-file'\n", encoding="utf-8")
    s = load_settings(
        config_path=cfg,
        environ={
            "SUPERGROK_ZED_ENV": str(env_file),
            "XAI_API_KEY": "from-process",
        },
    )
    assert s.api_key == "from-process"


def test_oauth_tokens_from_env_file(tmp_path: Path):
    cfg = tmp_path / "config.toml"
    cfg.write_text('auth_mode = "oauth"\n', encoding="utf-8")
    env_file = tmp_path / "env"
    env_file.write_text(
        "XAI_ACCESS_TOKEN='access'\n"
        "XAI_REFRESH_TOKEN='refresh'\n"
        "XAI_TOKEN_EXPIRES_AT='1710000000'\n",
        encoding="utf-8",
    )
    s = load_settings(
        config_path=cfg,
        environ={"SUPERGROK_ZED_ENV": str(env_file)},
    )
    assert s.access_token == "access"
    assert s.refresh_token == "refresh"
    assert s.token_expires_at == 1710000000.0
