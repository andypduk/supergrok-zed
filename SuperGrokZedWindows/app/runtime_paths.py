"""Resolve app / connector roots for source runs and frozen (PyInstaller) builds."""

from __future__ import annotations

import sys
from pathlib import Path


def is_frozen() -> bool:
    return bool(getattr(sys, "frozen", False)) or hasattr(sys, "_MEIPASS")


def app_root() -> Path:
    """Directory that contains the app (and Resources/ next to a frozen exe)."""
    if is_frozen():
        return Path(sys.executable).resolve().parent
    return Path(__file__).resolve().parents[1]


def meipass_dir() -> Path | None:
    """PyInstaller unpack directory for onefile; unused for onedir layout."""
    raw = getattr(sys, "_MEIPASS", None)
    return Path(raw) if raw else None


def connector_candidates(root: Path | None = None) -> list[Path]:
    base = root or app_root()
    return [
        base / "Resources" / "connector",
        base / "connector",
    ]


def find_connector_root(root: Path | None = None) -> Path | None:
    for path in connector_candidates(root):
        if path.is_dir():
            return path
    return None
