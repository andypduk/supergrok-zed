from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path

import uvicorn

from supergrok_zed.app import create_app
from supergrok_zed.config import (
    default_config_path,
    default_env_file_path,
    load_settings,
)
from supergrok_zed.logging_setup import configure_logging

DEFAULT_CONFIG_TOML = """# SuperGrok Zed Connector
host = "127.0.0.1"
port = 8787
default_model = "grok-4.5"
upstream = "https://api.x.ai/v1"
request_timeout_s = 600
connect_timeout_s = 10
max_retries = 2
log_level = "info"
log_prompts = false

[aliases]
supergrok = "grok-4.5"
grok = "grok-4.5"
"""

LAUNCH_AGENT_LABEL = "com.supergrok.zed.connector"


def init_config() -> Path:
    path = default_config_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists():
        print(f"Config already exists: {path}")
        return path
    path.write_text(DEFAULT_CONFIG_TOML, encoding="utf-8")
    print(f"Wrote {path}")
    return path


def serve() -> None:
    settings = load_settings()
    configure_logging(settings.log_level)
    if settings.host in {"0.0.0.0", "::"} and not settings.allow_remote:
        print(
            "Refusing to bind on all interfaces without SUPERGROK_ZED_ALLOW_REMOTE=1",
            file=sys.stderr,
        )
        sys.exit(2)
    app = create_app(settings)
    uvicorn.run(app, host=settings.host, port=settings.port, log_level=settings.log_level.lower())


def _plist_path() -> Path:
    return Path.home() / "Library" / "LaunchAgents" / f"{LAUNCH_AGENT_LABEL}.plist"


def _resolve_executable() -> str:
    # Prefer the installed console script path
    which = shutil.which("supergrok-zed")
    if which:
        return which
    return sys.executable


def install_launchagent() -> None:
    env_file = default_env_file_path()
    if not env_file.is_file():
        print(
            f"Missing {env_file}. Create it with:\n  XAI_API_KEY=your_key\nthen chmod 600 {env_file}",
            file=sys.stderr,
        )
        sys.exit(1)

    logs = Path.home() / "Library" / "Logs" / "supergrok-zed"
    logs.mkdir(parents=True, exist_ok=True)

    exe = _resolve_executable()
    if exe.endswith("python") or exe.endswith("python3"):
        # module form
        program_args = f"""
    <key>ProgramArguments</key>
    <array>
      <string>/bin/bash</string>
      <string>-lc</string>
      <string>set -a; source "{env_file}"; set +a; exec "{sys.executable}" -m supergrok_zed.cli serve</string>
    </array>
"""
    else:
        program_args = f"""
    <key>ProgramArguments</key>
    <array>
      <string>/bin/bash</string>
      <string>-lc</string>
      <string>set -a; source "{env_file}"; set +a; exec "{exe}" serve</string>
    </array>
"""

    plist = f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>{LAUNCH_AGENT_LABEL}</string>
{program_args}
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>StandardOutPath</key>
    <string>{logs / "stdout.log"}</string>
    <key>StandardErrorPath</key>
    <string>{logs / "stderr.log"}</string>
</dict>
</plist>
"""
    dest = _plist_path()
    dest.parent.mkdir(parents=True, exist_ok=True)
    if dest.exists():
        subprocess.run(["launchctl", "bootout", f"gui/{os.getuid()}/{LAUNCH_AGENT_LABEL}"], check=False)
    dest.write_text(plist, encoding="utf-8")
    subprocess.run(["launchctl", "bootstrap", f"gui/{os.getuid()}", str(dest)], check=True)
    print(f"Installed LaunchAgent: {dest}")


def uninstall_launchagent() -> None:
    dest = _plist_path()
    subprocess.run(["launchctl", "bootout", f"gui/{os.getuid()}/{LAUNCH_AGENT_LABEL}"], check=False)
    if dest.exists():
        dest.unlink()
        print(f"Removed {dest}")
    else:
        print("LaunchAgent not installed")


def main(argv: list[str] | None = None) -> None:
    parser = argparse.ArgumentParser(prog="supergrok-zed")
    sub = parser.add_subparsers(dest="command", required=True)

    sub.add_parser("serve", help="Run the connector")
    sub.add_parser("init-config", help="Write default config.toml if missing")
    sub.add_parser("install-launchagent", help="Install macOS LaunchAgent")
    sub.add_parser("uninstall-launchagent", help="Remove macOS LaunchAgent")

    args = parser.parse_args(argv)
    if args.command == "serve":
        serve()
    elif args.command == "init-config":
        init_config()
    elif args.command == "install-launchagent":
        install_launchagent()
    elif args.command == "uninstall-launchagent":
        uninstall_launchagent()
    else:
        parser.error(f"Unknown command {args.command}")


if __name__ == "__main__":
    main()
