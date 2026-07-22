from __future__ import annotations

import os
import tomllib
from dataclasses import dataclass, field
from pathlib import Path
from typing import Mapping

from supergrok_zed.envfile import merge_env_file_into
from supergrok_zed.paths import (
    default_config_path as _default_config_path,
    default_env_file_path as _default_env_file_path,
)

DEFAULT_ALIASES: dict[str, str] = {
    "supergrok": "grok-4.5",
    "grok": "grok-4.5",
}

KNOWN_MODELS: tuple[str, ...] = (
    "grok-4.5",
    "grok-4.3",
    "grok-4-1-fast-reasoning",
    "grok-4-1-fast-non-reasoning",
)

AUTH_MODE_API_KEY = "api_key"
AUTH_MODE_OAUTH = "oauth"
VALID_AUTH_MODES = frozenset({AUTH_MODE_API_KEY, AUTH_MODE_OAUTH})


def default_config_path() -> Path:
    return _default_config_path()


def default_env_file_path() -> Path:
    return _default_env_file_path()


@dataclass
class Settings:
    host: str = "127.0.0.1"
    port: int = 8787
    default_model: str = "grok-4.5"
    upstream: str = "https://api.x.ai/v1"
    request_timeout_s: float = 600.0
    connect_timeout_s: float = 10.0
    max_retries: int = 2
    log_level: str = "info"
    log_prompts: bool = False
    aliases: dict[str, str] = field(default_factory=lambda: dict(DEFAULT_ALIASES))
    auth_mode: str = AUTH_MODE_API_KEY
    api_key: str | None = None
    access_token: str | None = None
    refresh_token: str | None = None
    token_expires_at: float | None = None
    env_file_path: Path | None = None
    allow_remote: bool = False

    def bearer_token(self) -> str | None:
        if self.auth_mode == AUTH_MODE_OAUTH:
            return self.access_token
        return self.api_key

    def missing_auth_message(self) -> str:
        if self.auth_mode == AUTH_MODE_OAUTH:
            return (
                "XAI_ACCESS_TOKEN is not set "
                "(sign in with xAI in SuperGrok for Zed)"
            )
        return "XAI_API_KEY is not set"


def _parse_bool(value: str) -> bool:
    return value.strip().lower() in {"1", "true", "yes", "on"}


def _parse_expires_at(raw: str | None) -> float | None:
    if raw is None or not str(raw).strip():
        return None
    s = str(raw).strip()
    try:
        return float(s)
    except ValueError:
        return None


def load_settings(
    config_path: Path | None = None,
    environ: Mapping[str, str] | None = None,
) -> Settings:
    env = dict(os.environ if environ is None else environ)
    path = config_path
    if path is None:
        override = env.get("SUPERGROK_ZED_CONFIG")
        path = Path(override) if override else default_config_path()

    data: dict = {}
    if path.is_file():
        with path.open("rb") as f:
            data = tomllib.load(f)

    aliases = dict(DEFAULT_ALIASES)
    file_aliases = data.get("aliases") or {}
    if isinstance(file_aliases, dict):
        aliases.update({str(k): str(v) for k, v in file_aliases.items()})

    auth_mode_raw = str(data.get("auth_mode", AUTH_MODE_API_KEY)).strip().lower()
    if auth_mode_raw not in VALID_AUTH_MODES:
        auth_mode_raw = AUTH_MODE_API_KEY

    settings = Settings(
        host=str(data.get("host", "127.0.0.1")),
        port=int(data.get("port", 8787)),
        default_model=str(data.get("default_model", "grok-4.5")),
        upstream=str(data.get("upstream", "https://api.x.ai/v1")).rstrip("/"),
        request_timeout_s=float(data.get("request_timeout_s", 600)),
        connect_timeout_s=float(data.get("connect_timeout_s", 10)),
        max_retries=int(data.get("max_retries", 2)),
        log_level=str(data.get("log_level", "info")),
        log_prompts=bool(data.get("log_prompts", False)),
        aliases=aliases,
        auth_mode=auth_mode_raw,
        api_key=None,
        access_token=None,
        refresh_token=None,
        token_expires_at=None,
        env_file_path=None,
        allow_remote=False,
    )

    if "SUPERGROK_ZED_HOST" in env:
        settings.host = env["SUPERGROK_ZED_HOST"]
    if "SUPERGROK_ZED_PORT" in env:
        settings.port = int(env["SUPERGROK_ZED_PORT"])
    if "SUPERGROK_ZED_DEFAULT_MODEL" in env:
        settings.default_model = env["SUPERGROK_ZED_DEFAULT_MODEL"]
    if "SUPERGROK_ZED_UPSTREAM" in env:
        settings.upstream = env["SUPERGROK_ZED_UPSTREAM"].rstrip("/")
    if "SUPERGROK_ZED_LOG_LEVEL" in env:
        settings.log_level = env["SUPERGROK_ZED_LOG_LEVEL"]
    if "SUPERGROK_ZED_ALLOW_REMOTE" in env:
        settings.allow_remote = _parse_bool(env["SUPERGROK_ZED_ALLOW_REMOTE"])
    if "SUPERGROK_ZED_AUTH_MODE" in env:
        mode = env["SUPERGROK_ZED_AUTH_MODE"].strip().lower()
        if mode in VALID_AUTH_MODES:
            settings.auth_mode = mode

    env_file_override = env.get("SUPERGROK_ZED_ENV")
    settings.env_file_path = (
        Path(env_file_override) if env_file_override else default_env_file_path()
    )

    # Merge env file for missing secrets (Windows Task Scheduler has no bash source).
    # Process environment still wins when set.
    env = merge_env_file_into(env, settings.env_file_path, only_missing=True)

    # Mode-isolated credentials: only load secrets for the active mode.
    if settings.auth_mode == AUTH_MODE_OAUTH:
        access = env.get("XAI_ACCESS_TOKEN")
        if access is not None and access.strip():
            settings.access_token = access.strip()
        refresh = env.get("XAI_REFRESH_TOKEN")
        if refresh is not None and refresh.strip():
            settings.refresh_token = refresh.strip()
        settings.token_expires_at = _parse_expires_at(env.get("XAI_TOKEN_EXPIRES_AT"))
        settings.api_key = None
    else:
        key = env.get("XAI_API_KEY")
        if key is not None and key.strip():
            settings.api_key = key.strip()
        else:
            settings.api_key = None
        settings.access_token = None
        settings.refresh_token = None
        settings.token_expires_at = None

    return settings
