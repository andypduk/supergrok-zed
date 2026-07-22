"""Windows Task Scheduler install helpers for the connector."""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

from supergrok_zed.paths import default_env_file_path, default_logs_dir, is_windows

TASK_NAME = "SuperGrokZedConnector"


def _xml_escape(value: str) -> str:
    return (
        value.replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
        .replace('"', "&quot;")
    )


def resolve_serve_command(exe: str | None = None) -> tuple[str, list[str]]:
    """Return (executable, args) for `… serve`."""
    if exe is None:
        import shutil

        which = shutil.which("supergrok-zed")
        if which:
            return which, ["serve"]
        return sys.executable, ["-m", "supergrok_zed", "serve"]

    # Basename must work for Windows paths even when evaluated on POSIX test hosts.
    name = exe.replace("\\", "/").rsplit("/", 1)[-1].lower()
    if name.startswith("python"):
        return exe, ["-m", "supergrok_zed", "serve"]
    return exe, ["serve"]


def _quote_cmd(value: str) -> str:
    """Quote a value for cmd.exe."""
    if not value:
        return '""'
    if any(c in value for c in ' \t"&<>|^%'):
        escaped = value.replace('"', '""')
        return f'"{escaped}"'
    return value


def build_cmd_arguments(
    *,
    executable: str,
    arguments: list[str],
    env_file: Path,
    logs_dir: Path,
    host: str = "127.0.0.1",
    port: int = 8787,
) -> str:
    """Build the `/c …` argument string for cmd.exe."""
    stdout = logs_dir / "stdout.log"
    stderr = logs_dir / "stderr.log"
    args_joined = " ".join(_quote_cmd(a) for a in arguments)
    # set vars then exec; connector also loads env_file for secrets / refreshed tokens
    return (
        f"set SUPERGROK_ZED_HOST={_quote_cmd(host)}&& "
        f"set SUPERGROK_ZED_PORT={_quote_cmd(str(port))}&& "
        f"set SUPERGROK_ZED_ENV={_quote_cmd(str(env_file))}&& "
        f"{_quote_cmd(executable)} {args_joined} "
        f">> {_quote_cmd(str(stdout))} 2>> {_quote_cmd(str(stderr))}"
    )


def render_task_xml(
    *,
    executable: str,
    arguments: list[str],
    working_directory: str | None = None,
    env_file: Path | None = None,
    logs_dir: Path | None = None,
    host: str = "127.0.0.1",
    port: int = 8787,
    author: str = "SuperGrok for Zed",
) -> str:
    """Render a Task Scheduler 1.2 XML document (current user, logon trigger).

    Secrets come from the env file (loaded by the connector). Host/port/env path
    are injected via `cmd /c set …` because classic task XML has no Exec env block.
    """
    logs = logs_dir or default_logs_dir()
    env_path = env_file or default_env_file_path()
    cmd_args = build_cmd_arguments(
        executable=executable,
        arguments=arguments,
        env_file=env_path,
        logs_dir=logs,
        host=host,
        port=port,
    )

    working = ""
    if working_directory:
        working = (
            f"      <WorkingDirectory>{_xml_escape(working_directory)}</WorkingDirectory>\n"
        )

    return f"""<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Author>{_xml_escape(author)}</Author>
    <Description>SuperGrok Zed local OpenAI-compatible connector</Description>
    <URI>\\{_xml_escape(TASK_NAME)}</URI>
  </RegistrationInfo>
  <Triggers>
    <LogonTrigger>
      <Enabled>true</Enabled>
    </LogonTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>LeastPrivilege</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <IdleSettings>
      <StopOnIdleEnd>false</StopOnIdleEnd>
      <RestartOnIdle>false</RestartOnIdle>
    </IdleSettings>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>false</Hidden>
    <RunOnlyIfIdle>false</RunOnlyIfIdle>
    <WakeToRun>false</WakeToRun>
    <ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
    <Priority>7</Priority>
    <RestartOnFailure>
      <Interval>PT1M</Interval>
      <Count>3</Count>
    </RestartOnFailure>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>cmd.exe</Command>
      <Arguments>/c {_xml_escape(cmd_args)}</Arguments>
{working}    </Exec>
  </Actions>
</Task>
"""


def task_xml_path() -> Path:
    return default_logs_dir().parent / "SuperGrokZedConnector.task.xml"


def install_windows_task(
    *,
    executable: str | None = None,
    host: str = "127.0.0.1",
    port: int = 8787,
) -> Path:
    if not is_windows():
        raise RuntimeError("install-windows-task is only available on Windows")

    env_file = default_env_file_path()
    if not env_file.is_file():
        raise FileNotFoundError(
            f"Missing {env_file}. Create it with XAI_API_KEY=… (or sign in via the tray app)."
        )

    logs = default_logs_dir()
    logs.mkdir(parents=True, exist_ok=True)

    exe, args = resolve_serve_command(executable)
    xml = render_task_xml(
        executable=exe,
        arguments=args,
        env_file=env_file,
        logs_dir=logs,
        host=host,
        port=port,
        working_directory=str(Path(exe).resolve().parent),
    )
    dest = task_xml_path()
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_bytes(xml.encode("utf-16"))

    subprocess.run(
        ["schtasks", "/Delete", "/TN", TASK_NAME, "/F"],
        check=False,
        capture_output=True,
    )
    result = subprocess.run(
        ["schtasks", "/Create", "/TN", TASK_NAME, "/XML", str(dest), "/F"],
        check=False,
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        detail = (result.stderr or result.stdout or "").strip()
        raise RuntimeError(f"schtasks create failed ({result.returncode}): {detail}")

    subprocess.run(
        ["schtasks", "/Run", "/TN", TASK_NAME],
        check=False,
        capture_output=True,
    )
    return dest


def uninstall_windows_task() -> bool:
    if not is_windows():
        raise RuntimeError("uninstall-windows-task is only available on Windows")
    result = subprocess.run(
        ["schtasks", "/Delete", "/TN", TASK_NAME, "/F"],
        check=False,
        capture_output=True,
        text=True,
    )
    dest = task_xml_path()
    if dest.exists():
        dest.unlink()
    return result.returncode == 0


def is_windows_task_installed() -> bool:
    if not is_windows():
        return False
    result = subprocess.run(
        ["schtasks", "/Query", "/TN", TASK_NAME],
        check=False,
        capture_output=True,
    )
    return result.returncode == 0
