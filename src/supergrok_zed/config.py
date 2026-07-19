from __future__ import annotations

import os
import tomllib
from dataclasses import dataclass, field
from pathlib import Path
from typing import Mapping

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


def default_config_path() -> Path:
    return Path.home() / ".config" / "supergrok-zed" / "config.toml"


def default_env_file_path() -> Path:
    return Path.home() / ".config" / "supergrok-zed" / "env"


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
    api_key: str | None = None
    allow_remote: bool = False


def _parse_bool(value: str) -> bool:
    return value.strip().lower() in {"1", "true", "yes", "on"}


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
        api_key=None,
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

    key = env.get("XAI_API_KEY")
    if key is not None and key.strip():
        settings.api_key = key.strip()
    else:
        settings.api_key = None

    return settings
