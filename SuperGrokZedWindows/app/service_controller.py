"""Start/stop the connector via Windows Task Scheduler (or local process fallback)."""

from __future__ import annotations

import shutil
import subprocess
import sys
import time
from pathlib import Path

from app.models import ConnectorConfig, is_windows, logs_dir

TASK_NAME = "SuperGrokZedConnector"


class ServiceError(Exception):
    pass


class ServiceController:
    def __init__(
        self,
        *,
        app_root: Path | None = None,
        connector_root: Path | None = None,
    ) -> None:
        # SuperGrokZedWindows/ when running from source; install dir when frozen.
        self.app_root = app_root or Path(__file__).resolve().parents[1]
        self._connector_root = connector_root

    def connector_root(self) -> Path:
        if self._connector_root is not None:
            return self._connector_root
        candidates = [
            self.app_root / "Resources" / "connector",
            self.app_root / "connector",
            # Dev: use repo venv / system python — no bundled tree required.
        ]
        for path in candidates:
            if path.is_dir():
                return path
        raise ServiceError(
            "Bundled connector is missing. Run scripts/bundle-connector.ps1 "
            "to place Resources/connector, then rebuild."
        )

    def bundled_serve_command(self) -> tuple[str, list[str]]:
        try:
            root = self.connector_root()
        except ServiceError:
            # Development fallback: current interpreter + installed package.
            return sys.executable, ["-m", "supergrok_zed", "serve"]

        module_args = ["-m", "supergrok_zed", "serve"]
        for name in ("Scripts/python.exe", "Scripts/python", "bin/python.exe", "bin/python"):
            python = root / name
            if python.is_file():
                return str(python), module_args
        script = root / "Scripts" / "supergrok-zed.exe"
        if script.is_file():
            return str(script), ["serve"]
        raise ServiceError(
            "Bundled connector is missing a python executable under Resources/connector."
        )

    def is_task_installed(self) -> bool:
        if not is_windows():
            return False
        result = subprocess.run(
            ["schtasks", "/Query", "/TN", TASK_NAME],
            check=False,
            capture_output=True,
        )
        return result.returncode == 0

    def install_and_start(self, config: ConnectorConfig, env_file: Path) -> None:
        from supergrok_zed.windows_task import render_task_xml

        if not env_file.is_file():
            raise ServiceError(f"Missing credentials env file: {env_file}")

        logs = logs_dir()
        logs.mkdir(parents=True, exist_ok=True)
        exe, args = self.bundled_serve_command()

        if is_windows():
            xml = render_task_xml(
                executable=exe,
                arguments=args,
                env_file=env_file,
                logs_dir=logs,
                host=config.host,
                port=config.port,
                working_directory=str(Path(exe).resolve().parent),
            )
            xml_path = logs.parent / "SuperGrokZedConnector.task.xml"
            xml_path.write_bytes(xml.encode("utf-16"))
            subprocess.run(
                ["schtasks", "/Delete", "/TN", TASK_NAME, "/F"],
                check=False,
                capture_output=True,
            )
            created = subprocess.run(
                ["schtasks", "/Create", "/TN", TASK_NAME, "/XML", str(xml_path), "/F"],
                check=False,
                capture_output=True,
                text=True,
            )
            if created.returncode != 0:
                detail = (created.stderr or created.stdout or "").strip()
                raise ServiceError(f"schtasks create failed: {detail}")
            run = subprocess.run(
                ["schtasks", "/Run", "/TN", TASK_NAME],
                check=False,
                capture_output=True,
                text=True,
            )
            if run.returncode != 0:
                detail = (run.stderr or run.stdout or "").strip()
                raise ServiceError(f"schtasks run failed: {detail}")
            return

        # Non-Windows: spawn a detached background process for local smoke tests.
        env = {
            **dict(**{k: v for k, v in __import__("os").environ.items()}),
            "SUPERGROK_ZED_HOST": config.host,
            "SUPERGROK_ZED_PORT": str(config.port),
            "SUPERGROK_ZED_ENV": str(env_file),
        }
        # Load env file into process env for secrets.
        try:
            from supergrok_zed.envfile import load_env_file

            env.update(load_env_file(env_file))
        except Exception:
            pass
        stdout = open(logs / "stdout.log", "a", encoding="utf-8")
        stderr = open(logs / "stderr.log", "a", encoding="utf-8")
        proc = subprocess.Popen(
            [exe, *args],
            env=env,
            stdout=stdout,
            stderr=stderr,
            start_new_session=True,
        )
        pid_path = logs.parent / "connector.pid"
        pid_path.write_text(str(proc.pid), encoding="utf-8")

    def stop(self) -> None:
        if is_windows():
            subprocess.run(
                ["schtasks", "/End", "/TN", TASK_NAME],
                check=False,
                capture_output=True,
            )
            subprocess.run(
                ["schtasks", "/Delete", "/TN", TASK_NAME, "/F"],
                check=False,
                capture_output=True,
            )
            return

        pid_path = logs_dir().parent / "connector.pid"
        if pid_path.is_file():
            try:
                pid = int(pid_path.read_text(encoding="utf-8").strip())
                import os
                import signal

                os.kill(pid, signal.SIGTERM)
            except (ValueError, OSError):
                pass
            pid_path.unlink(missing_ok=True)

        # Best-effort: kill listeners on the default port via pkill pattern.
        if shutil.which("pkill"):
            subprocess.run(
                ["pkill", "-f", "supergrok_zed.*serve"],
                check=False,
                capture_output=True,
            )

    def wait_until_healthy(self, health_url: str, *, timeout_s: float = 20.0) -> bool:
        from app.health_client import HealthClient

        health = HealthClient()
        deadline = time.time() + timeout_s
        while time.time() < deadline:
            if health.is_healthy(health_url):
                return True
            time.sleep(0.4)
        return False
