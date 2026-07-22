from __future__ import annotations

import sys
from dataclasses import dataclass, field
from enum import Enum
from pathlib import Path
from typing import Mapping

try:
    from supergrok_zed.paths import (
        default_config_dir as _sg_config_dir,
        default_config_path as _sg_config_path,
        default_env_file_path as _sg_env_path,
        default_logs_dir as _sg_logs_dir,
        harden_private_file,
        is_windows,
    )
except ImportError:  # pragma: no cover
    import os

    def is_windows() -> bool:
        return sys.platform == "win32"

    def _sg_config_dir() -> Path:
        if is_windows():
            appdata = os.environ.get("APPDATA")
            if appdata:
                return Path(appdata) / "SuperGrokZed"
            return Path.home() / "AppData" / "Roaming" / "SuperGrokZed"
        return Path.home() / ".config" / "supergrok-zed"

    def _sg_config_path() -> Path:
        return _sg_config_dir() / "config.toml"

    def _sg_env_path() -> Path:
        return _sg_config_dir() / "env"

    def _sg_logs_dir() -> Path:
        if is_windows():
            local = os.environ.get("LOCALAPPDATA")
            if local:
                return Path(local) / "SuperGrokZed" / "Logs"
            return Path.home() / "AppData" / "Local" / "SuperGrokZed" / "Logs"
        return Path.home() / "Library" / "Logs" / "supergrok-zed"

    def harden_private_file(path: Path) -> None:
        if not is_windows():
            try:
                path.chmod(0o600)
            except OSError:
                pass


def config_dir() -> Path:
    return _sg_config_dir()


def config_path() -> Path:
    return _sg_config_path()


def env_file_path() -> Path:
    return _sg_env_path()


def logs_dir() -> Path:
    return _sg_logs_dir()


class AuthMode(str, Enum):
    API_KEY = "api_key"
    OAUTH = "oauth"

    @property
    def display_name(self) -> str:
        if self is AuthMode.API_KEY:
            return "API key"
        return "Subscription (OAuth)"


@dataclass
class ConnectorConfig:
    host: str = "127.0.0.1"
    port: int = 8787
    default_model: str = "grok-4.5"
    upstream: str = "https://api.x.ai/v1"
    request_timeout_s: float = 600.0
    connect_timeout_s: float = 10.0
    max_retries: int = 2
    log_level: str = "info"
    log_prompts: bool = False
    auth_mode: AuthMode = AuthMode.API_KEY
    aliases: dict[str, str] = field(
        default_factory=lambda: {"supergrok": "grok-4.5", "grok": "grok-4.5"}
    )

    @property
    def health_url(self) -> str:
        return f"http://{self.host}:{self.port}/healthz"

    @property
    def open_ai_base_url(self) -> str:
        return f"http://{self.host}:{self.port}/v1"


@dataclass
class OAuthTokens:
    access_token: str
    refresh_token: str
    expires_at: float

    @property
    def has_usable_session(self) -> bool:
        return bool(self.access_token) and bool(self.refresh_token)

    def to_json_dict(self) -> dict[str, object]:
        return {
            "accessToken": self.access_token,
            "refreshToken": self.refresh_token,
            "expiresAt": self.expires_at,
        }

    @classmethod
    def from_json_dict(cls, data: Mapping[str, object]) -> OAuthTokens:
        return cls(
            access_token=str(data.get("accessToken") or data.get("access_token") or ""),
            refresh_token=str(data.get("refreshToken") or data.get("refresh_token") or ""),
            expires_at=float(data.get("expiresAt") or data.get("expires_at") or 0),
        )
