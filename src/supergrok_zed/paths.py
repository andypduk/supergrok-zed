"""Platform-aware paths for config, env, and logs."""

from __future__ import annotations

import os
import sys
from pathlib import Path


def is_windows() -> bool:
    return sys.platform == "win32"


def is_macos() -> bool:
    return sys.platform == "darwin"


def default_config_dir() -> Path:
    """Directory for config.toml and env.

    - Windows: %APPDATA%\\SuperGrokZed
    - macOS/Linux: ~/.config/supergrok-zed
    """
    if is_windows():
        appdata = os.environ.get("APPDATA")
        if appdata:
            return Path(appdata) / "SuperGrokZed"
        return Path.home() / "AppData" / "Roaming" / "SuperGrokZed"
    return Path.home() / ".config" / "supergrok-zed"


def default_config_path() -> Path:
    return default_config_dir() / "config.toml"


def default_env_file_path() -> Path:
    return default_config_dir() / "env"


def default_logs_dir() -> Path:
    """Directory for connector stdout/stderr logs."""
    if is_windows():
        local = os.environ.get("LOCALAPPDATA")
        if local:
            return Path(local) / "SuperGrokZed" / "Logs"
        return Path.home() / "AppData" / "Local" / "SuperGrokZed" / "Logs"
    if is_macos():
        return Path.home() / "Library" / "Logs" / "supergrok-zed"
    # Linux / other Unix
    xdg = os.environ.get("XDG_STATE_HOME")
    if xdg:
        return Path(xdg) / "supergrok-zed" / "logs"
    return Path.home() / ".local" / "state" / "supergrok-zed" / "logs"


def harden_private_file(path: Path) -> None:
    """Best-effort owner-only permissions (POSIX chmod 0600; no-op on Windows)."""
    if is_windows():
        return
    try:
        path.chmod(0o600)
    except OSError:
        pass
