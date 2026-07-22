from __future__ import annotations

import json
import re
from pathlib import Path

from app.models import (
    AuthMode,
    ConnectorConfig,
    OAuthTokens,
    config_dir,
    config_path,
    env_file_path,
    harden_private_file,
)

_KEY_RE = re.compile(
    r"^(host|port|default_model|upstream|request_timeout_s|connect_timeout_s|"
    r"max_retries|log_level|log_prompts|auth_mode)\s*=\s*(.+)$"
)


def _toml_string(value: str) -> str:
    escaped = value.replace("\\", "\\\\").replace('"', '\\"')
    return f'"{escaped}"'


def _toml_number(value: float) -> str:
    if float(value).is_integer():
        return str(int(value))
    return str(value)


def _unquote(raw: str) -> str:
    s = raw.strip()
    if len(s) >= 2 and s[0] == '"' and s[-1] == '"':
        return s[1:-1].replace('\\"', '"').replace("\\\\", "\\")
    if len(s) >= 2 and s[0] == "'" and s[-1] == "'":
        return s[1:-1]
    return s


def _bash_single_quote(value: str) -> str:
    return "'" + value.replace("'", "'\\''") + "'"


def _parse_bool(raw: str) -> bool:
    return _unquote(raw).strip().lower() in {"1", "true", "yes", "on"}


class ConfigStore:
    def __init__(
        self,
        *,
        directory: Path | None = None,
        config_file: Path | None = None,
        env_file: Path | None = None,
    ) -> None:
        self.directory = directory or config_dir()
        self.config_file = config_file or (self.directory / "config.toml")
        self.env_file = env_file or (self.directory / "env")
        if config_file is None and directory is None:
            self.config_file = config_path()
            self.env_file = env_file_path()
            self.directory = self.config_file.parent

    def ensure_defaults_if_missing(self) -> None:
        self.directory.mkdir(parents=True, exist_ok=True)
        if not self.config_file.is_file():
            self.save(ConnectorConfig())

    def load(self) -> ConnectorConfig:
        if not self.config_file.is_file():
            return ConnectorConfig()
        return self.parse(self.config_file.read_text(encoding="utf-8"))

    def save(self, config: ConnectorConfig) -> None:
        self.directory.mkdir(parents=True, exist_ok=True)
        self.config_file.write_text(self.render(config), encoding="utf-8")

    def write_env_file(
        self,
        *,
        auth_mode: AuthMode,
        api_key: str | None,
        oauth: OAuthTokens | None,
    ) -> None:
        self.directory.mkdir(parents=True, exist_ok=True)
        if auth_mode is AuthMode.API_KEY:
            body = f"XAI_API_KEY={_bash_single_quote(api_key or '')}\n"
        elif oauth and oauth.has_usable_session:
            body = (
                f"XAI_ACCESS_TOKEN={_bash_single_quote(oauth.access_token)}\n"
                f"XAI_REFRESH_TOKEN={_bash_single_quote(oauth.refresh_token)}\n"
                f"XAI_TOKEN_EXPIRES_AT={_bash_single_quote(str(int(oauth.expires_at)))}\n"
            )
        else:
            body = "# oauth — sign in with xAI in SuperGrok for Zed\n"
        self.env_file.write_text(body, encoding="utf-8")
        harden_private_file(self.env_file)

    def sync_oauth_tokens_from_env(self) -> OAuthTokens | None:
        if not self.env_file.is_file():
            return None
        text = self.env_file.read_text(encoding="utf-8")
        access = refresh = None
        expires: float | None = None
        for raw_line in text.splitlines():
            line = raw_line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            key, raw_val = line.split("=", 1)
            value = _unquote(raw_val) if raw_val.strip()[:1] == '"' else (
                raw_val.strip()[1:-1].replace("'\\''", "'")
                if raw_val.strip()[:1] == "'" and raw_val.strip().endswith("'")
                else raw_val.strip()
            )
            if key == "XAI_ACCESS_TOKEN":
                access = value
            elif key == "XAI_REFRESH_TOKEN":
                refresh = value
            elif key == "XAI_TOKEN_EXPIRES_AT":
                try:
                    expires = float(value)
                except ValueError:
                    expires = None
        if not access or not refresh:
            return None
        return OAuthTokens(
            access_token=access,
            refresh_token=refresh,
            expires_at=expires or 0.0,
        )

    @staticmethod
    def render(config: ConnectorConfig) -> str:
        lines = [
            "# SuperGrok Zed Connector",
            f"host = {_toml_string(config.host)}",
            f"port = {int(config.port)}",
            f"default_model = {_toml_string(config.default_model)}",
            f"upstream = {_toml_string(config.upstream)}",
            f"request_timeout_s = {_toml_number(config.request_timeout_s)}",
            f"connect_timeout_s = {_toml_number(config.connect_timeout_s)}",
            f"max_retries = {int(config.max_retries)}",
            f"log_level = {_toml_string(config.log_level)}",
            f"log_prompts = {'true' if config.log_prompts else 'false'}",
            f"auth_mode = {_toml_string(config.auth_mode.value)}",
            "",
            "[aliases]",
        ]
        for key, value in sorted(config.aliases.items()):
            lines.append(f"{key} = {_toml_string(value)}")
        lines.append("")
        return "\n".join(lines)

    @staticmethod
    def parse(text: str) -> ConnectorConfig:
        cfg = ConnectorConfig()
        section = None
        aliases: dict[str, str] = dict(cfg.aliases)
        for raw_line in text.splitlines():
            line = raw_line.strip()
            if not line or line.startswith("#"):
                continue
            if line.startswith("[") and line.endswith("]"):
                section = line[1:-1].strip()
                continue
            if section == "aliases":
                if "=" in line:
                    k, v = line.split("=", 1)
                    aliases[k.strip()] = _unquote(v)
                continue
            m = _KEY_RE.match(line)
            if not m:
                continue
            key, raw = m.group(1), m.group(2)
            if key == "host":
                cfg.host = _unquote(raw)
            elif key == "port":
                cfg.port = int(_unquote(raw))
            elif key == "default_model":
                cfg.default_model = _unquote(raw)
            elif key == "upstream":
                cfg.upstream = _unquote(raw)
            elif key == "request_timeout_s":
                cfg.request_timeout_s = float(_unquote(raw))
            elif key == "connect_timeout_s":
                cfg.connect_timeout_s = float(_unquote(raw))
            elif key == "max_retries":
                cfg.max_retries = int(_unquote(raw))
            elif key == "log_level":
                cfg.log_level = _unquote(raw)
            elif key == "log_prompts":
                cfg.log_prompts = _parse_bool(raw)
            elif key == "auth_mode":
                mode = _unquote(raw).strip().lower()
                cfg.auth_mode = AuthMode.OAUTH if mode == "oauth" else AuthMode.API_KEY
        cfg.aliases = aliases
        # UI always locks host to loopback.
        cfg.host = "127.0.0.1"
        return cfg


def tokens_to_keyring_payload(tokens: OAuthTokens) -> str:
    return json.dumps(tokens.to_json_dict())


def tokens_from_keyring_payload(raw: str) -> OAuthTokens:
    return OAuthTokens.from_json_dict(json.loads(raw))
