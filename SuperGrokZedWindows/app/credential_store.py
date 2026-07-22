"""Credential storage via keyring (Windows Credential Manager) with DPAPI-ish fallback."""

from __future__ import annotations

import json
from typing import Protocol

from app.config_store import tokens_from_keyring_payload, tokens_to_keyring_payload
from app.models import OAuthTokens

SERVICE = "com.andypduk.supergrok-zed"
API_KEY_ACCOUNT = "xai-api-key"
OAUTH_ACCOUNT = "xai-oauth-tokens"


class CredentialBackend(Protocol):
    def set_password(self, service: str, username: str, password: str) -> None: ...
    def get_password(self, service: str, username: str) -> str | None: ...
    def delete_password(self, service: str, username: str) -> None: ...


class KeyringBackend:
    def set_password(self, service: str, username: str, password: str) -> None:
        import keyring

        keyring.set_password(service, username, password)

    def get_password(self, service: str, username: str) -> str | None:
        import keyring

        return keyring.get_password(service, username)

    def delete_password(self, service: str, username: str) -> None:
        import keyring
        from keyring.errors import PasswordDeleteError

        try:
            keyring.delete_password(service, username)
        except PasswordDeleteError:
            pass


class MemoryBackend:
    """In-memory backend for tests."""

    def __init__(self) -> None:
        self._data: dict[tuple[str, str], str] = {}

    def set_password(self, service: str, username: str, password: str) -> None:
        self._data[(service, username)] = password

    def get_password(self, service: str, username: str) -> str | None:
        return self._data.get((service, username))

    def delete_password(self, service: str, username: str) -> None:
        self._data.pop((service, username), None)


class CredentialStore:
    def __init__(self, backend: CredentialBackend | None = None) -> None:
        self._backend = backend or KeyringBackend()

    def save_api_key(self, key: str) -> None:
        self._backend.set_password(SERVICE, API_KEY_ACCOUNT, key)

    def load_api_key(self) -> str | None:
        value = self._backend.get_password(SERVICE, API_KEY_ACCOUNT)
        if value is None or not value.strip():
            return None
        return value

    def delete_api_key(self) -> None:
        self._backend.delete_password(SERVICE, API_KEY_ACCOUNT)

    def save_oauth_tokens(self, tokens: OAuthTokens) -> None:
        self._backend.set_password(
            SERVICE, OAUTH_ACCOUNT, tokens_to_keyring_payload(tokens)
        )

    def load_oauth_tokens(self) -> OAuthTokens | None:
        raw = self._backend.get_password(SERVICE, OAUTH_ACCOUNT)
        if not raw:
            return None
        try:
            return tokens_from_keyring_payload(raw)
        except (json.JSONDecodeError, TypeError, ValueError):
            return None

    def delete_oauth_tokens(self) -> None:
        self._backend.delete_password(SERVICE, OAUTH_ACCOUNT)
