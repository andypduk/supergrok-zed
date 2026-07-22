from __future__ import annotations

import threading
import time
from enum import Enum, auto

from app.config_store import ConfigStore
from app.credential_store import CredentialStore
from app.health_client import HealthClient
from app.models import AuthMode, ConnectorConfig
from app.service_controller import ServiceController, ServiceError


class ServiceStatus(Enum):
    STOPPED = auto()
    STARTING = auto()
    CONNECTED = auto()
    ERROR = auto()

    @property
    def title(self) -> str:
        return {
            ServiceStatus.STOPPED: "Stopped",
            ServiceStatus.STARTING: "Starting…",
            ServiceStatus.CONNECTED: "Connected",
            ServiceStatus.ERROR: "Error",
        }[self]

    @property
    def is_connected(self) -> bool:
        return self is ServiceStatus.CONNECTED


class ServiceStore:
    HEALTH_FAILURE_THRESHOLD = 2

    def __init__(
        self,
        *,
        health: HealthClient | None = None,
        config_store: ConfigStore | None = None,
        credentials: CredentialStore | None = None,
        controller: ServiceController | None = None,
    ) -> None:
        self.health = health or HealthClient()
        self.config_store = config_store or ConfigStore()
        self.credentials = credentials or CredentialStore()
        self.controller = controller or ServiceController()

        self.status = ServiceStatus.STOPPED
        self.last_error: str | None = None
        self.config = ConnectorConfig()
        self.has_api_key = False
        self.has_oauth_session = False
        self.wants_running = False

        self._lock = threading.RLock()
        self._poll_stop = threading.Event()
        self._poll_thread: threading.Thread | None = None
        self._consecutive_failures = 0
        self._listeners: list = []

        self.reload_from_disk()

    # --- observers (tray / settings) ---

    def add_listener(self, callback) -> None:
        self._listeners.append(callback)

    def _notify(self) -> None:
        for cb in list(self._listeners):
            try:
                cb()
            except Exception:
                pass

    def reload_from_disk(self) -> None:
        with self._lock:
            try:
                self.config = self.config_store.load()
            except Exception:
                self.config = ConnectorConfig()
            self.has_api_key = bool(self.credentials.load_api_key())
            if self.config.auth_mode is AuthMode.OAUTH:
                synced = self.config_store.sync_oauth_tokens_from_env()
                if synced and synced.has_usable_session:
                    self.credentials.save_oauth_tokens(synced)
            tokens = self.credentials.load_oauth_tokens()
            self.has_oauth_session = bool(tokens and tokens.has_usable_session)
        self._notify()

    @property
    def has_active_credentials(self) -> bool:
        if self.config.auth_mode is AuthMode.API_KEY:
            return self.has_api_key
        return self.has_oauth_session

    @property
    def credentials_hint(self) -> str:
        if self.config.auth_mode is AuthMode.API_KEY:
            return "Add an API key in Settings before starting."
        return "Sign in with xAI in Settings before starting."

    @property
    def base_url(self) -> str:
        return self.config.open_ai_base_url

    @property
    def zed_snippet(self) -> str:
        return f"""// Merge these keys into your existing Zed settings.json root object.
// Do not paste as a second JSON object after the closing brace.
// In Agent settings, set OpenAI API key to any dummy value (e.g. local).
// Select model "supergrok" (not gpt-*). api_url routes ALL openai provider traffic to the connector.
"language_models": {{
  "openai": {{
    "api_url": "{self.base_url}",
    "available_models": [
      {{
        "name": "supergrok",
        "display_name": "SuperGrok (local connector)",
        "max_tokens": 128000
      }},
      {{
        "name": "grok-4.5",
        "display_name": "Grok 4.5 (local connector)",
        "max_tokens": 128000
      }}
    ]
  }}
}},
"agent": {{
  "default_model": {{
    "provider": "openai",
    "model": "supergrok"
  }}
}}
"""

    def save_config(self, config: ConnectorConfig) -> None:
        config.host = "127.0.0.1"
        self.config_store.save(config)
        self.config = config
        self._notify()

    def rewrite_env_from_credentials(self) -> None:
        api_key = self.credentials.load_api_key()
        oauth = self.credentials.load_oauth_tokens()
        self.config_store.write_env_file(
            auth_mode=self.config.auth_mode,
            api_key=api_key,
            oauth=oauth,
        )
        self.reload_from_disk()

    def set_auth_mode(self, mode: AuthMode, *, restart_if_running: bool = True) -> None:
        config = ConnectorConfig(**{**self.config.__dict__, "auth_mode": mode})
        # dataclasses: rebuild cleanly
        config = ConnectorConfig(
            host="127.0.0.1",
            port=self.config.port,
            default_model=self.config.default_model,
            upstream=self.config.upstream,
            request_timeout_s=self.config.request_timeout_s,
            connect_timeout_s=self.config.connect_timeout_s,
            max_retries=self.config.max_retries,
            log_level=self.config.log_level,
            log_prompts=self.config.log_prompts,
            auth_mode=mode,
            aliases=dict(self.config.aliases),
        )
        self.save_config(config)
        self.rewrite_env_from_credentials()
        if restart_if_running and (
            self.wants_running
            or self.status.is_connected
            or self.status is ServiceStatus.STARTING
        ):
            self.stop()
            if self.has_active_credentials:
                self.start()

    def begin_lifecycle(self) -> None:
        self._poll_stop.clear()
        if self._poll_thread is None or not self._poll_thread.is_alive():
            self._poll_thread = threading.Thread(
                target=self._poll_loop, name="supergrok-health", daemon=True
            )
            self._poll_thread.start()
        threading.Thread(target=self.adopt_existing, daemon=True).start()

    def shutdown_lifecycle(self) -> None:
        self._poll_stop.set()

    def adopt_existing(self) -> None:
        self.refresh_health(allow_recover=False)
        if self.status.is_connected:
            self.wants_running = True
            self._notify()
            return
        if self.controller.is_task_installed() and self.has_active_credentials:
            self.wants_running = True
            self.recover_if_needed(reason="adopt")

    def start(self) -> None:
        with self._lock:
            if not self.has_active_credentials:
                self.status = ServiceStatus.ERROR
                self.last_error = self.credentials_hint
                self._notify()
                return
            self.wants_running = True
            self.status = ServiceStatus.STARTING
            self.last_error = None
            self._notify()
        try:
            self.config_store.ensure_defaults_if_missing()
            self.save_config(self.config)
            self.rewrite_env_from_credentials()
            self.controller.install_and_start(self.config, self.config_store.env_file)
            ok = self.controller.wait_until_healthy(self.config.health_url, timeout_s=25)
            with self._lock:
                if ok:
                    self.status = ServiceStatus.CONNECTED
                    self._consecutive_failures = 0
                else:
                    self.status = ServiceStatus.ERROR
                    self.last_error = "Connector did not become healthy in time."
        except ServiceError as exc:
            with self._lock:
                self.status = ServiceStatus.ERROR
                self.last_error = str(exc)
        except Exception as exc:  # noqa: BLE001
            with self._lock:
                self.status = ServiceStatus.ERROR
                self.last_error = str(exc)
        self._notify()

    def stop(self) -> None:
        with self._lock:
            self.wants_running = False
            self.status = ServiceStatus.STOPPED
            self.last_error = None
        try:
            self.controller.stop()
        except Exception as exc:  # noqa: BLE001
            with self._lock:
                self.status = ServiceStatus.ERROR
                self.last_error = str(exc)
        self._notify()

    def refresh_health(self, *, allow_recover: bool = True) -> None:
        healthy = self.health.is_healthy(self.config.health_url)
        with self._lock:
            if healthy:
                self._consecutive_failures = 0
                if self.status is not ServiceStatus.STARTING or self.wants_running:
                    self.status = ServiceStatus.CONNECTED
                    self.last_error = None
            else:
                self._consecutive_failures += 1
                if self.status is ServiceStatus.STARTING:
                    pass
                elif self.wants_running:
                    if self._consecutive_failures >= self.HEALTH_FAILURE_THRESHOLD:
                        self.status = ServiceStatus.STOPPED
                else:
                    self.status = ServiceStatus.STOPPED
        self._notify()
        if (
            allow_recover
            and self.wants_running
            and not healthy
            and self._consecutive_failures >= self.HEALTH_FAILURE_THRESHOLD
        ):
            self.recover_if_needed(reason="health")

    def recover_if_needed(self, *, reason: str) -> None:
        if not self.wants_running or not self.has_active_credentials:
            return
        try:
            self.controller.stop()
            time.sleep(0.5)
            self.controller.install_and_start(self.config, self.config_store.env_file)
            ok = self.controller.wait_until_healthy(self.config.health_url, timeout_s=20)
            with self._lock:
                if ok:
                    self.status = ServiceStatus.CONNECTED
                    self._consecutive_failures = 0
                    self.last_error = None
                else:
                    self.status = ServiceStatus.ERROR
                    self.last_error = f"Recovery failed ({reason})."
        except Exception as exc:  # noqa: BLE001
            with self._lock:
                self.status = ServiceStatus.ERROR
                self.last_error = str(exc)
        self._notify()

    def _poll_loop(self) -> None:
        while not self._poll_stop.wait(2.5):
            try:
                self.refresh_health(allow_recover=True)
            except Exception:
                pass
