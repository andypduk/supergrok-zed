"""Parse KEY=value env files written for bash `source` (single-quoted values)."""

from __future__ import annotations

from pathlib import Path
from typing import Mapping


def unquote_env_value(raw: str) -> str:
    s = raw.strip()
    if len(s) >= 2 and s[0] == "'" and s[-1] == "'":
        inner = s[1:-1]
        return inner.replace("'\\''", "'")
    if len(s) >= 2 and s[0] == '"' and s[-1] == '"':
        return s[1:-1].replace('\\"', '"').replace("\\\\", "\\")
    return s


def parse_env_file(text: str) -> dict[str, str]:
    out: dict[str, str] = {}
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("export "):
            line = line[7:].lstrip()
        if "=" not in line:
            continue
        key, raw_val = line.split("=", 1)
        key = key.strip()
        if not key:
            continue
        out[key] = unquote_env_value(raw_val)
    return out


def load_env_file(path: Path) -> dict[str, str]:
    if not path.is_file():
        return {}
    return parse_env_file(path.read_text(encoding="utf-8"))


def merge_env_file_into(
    environ: Mapping[str, str],
    path: Path,
    *,
    only_missing: bool = True,
) -> dict[str, str]:
    """Return a copy of environ with env-file keys applied.

    When only_missing is True, process env wins over the file (matches
    LaunchAgent / Task Scheduler injection taking precedence).
    """
    merged = dict(environ)
    file_vars = load_env_file(path)
    for key, value in file_vars.items():
        if only_missing and key in merged and str(merged[key]).strip():
            continue
        merged[key] = value
    return merged
