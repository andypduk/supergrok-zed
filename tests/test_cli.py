import sys
from pathlib import Path

from supergrok_zed.cli import (
    DEFAULT_CONFIG_TOML,
    _is_python_interpreter,
    _launchagent_bash_command,
    _render_launchagent_plist,
    _resolve_executable,
    init_config,
)


def test_init_config_writes_file(tmp_path, monkeypatch):
    target = tmp_path / "config.toml"
    monkeypatch.setattr("supergrok_zed.cli.default_config_path", lambda: target)
    assert init_config() == target
    assert target.is_file()
    text = target.read_text(encoding="utf-8")
    assert "default_model" in text
    assert "supergrok" in text
    # second call does not overwrite
    target.write_text("keep=1\n", encoding="utf-8")
    init_config()
    assert target.read_text(encoding="utf-8") == "keep=1\n"


def test_resolve_executable_prefers_console_script(monkeypatch):
    monkeypatch.setattr(
        "supergrok_zed.cli.shutil.which",
        lambda name: "/opt/bin/supergrok-zed" if name == "supergrok-zed" else None,
    )
    assert _resolve_executable() == "/opt/bin/supergrok-zed"


def test_resolve_executable_falls_back_to_sys_executable(monkeypatch):
    monkeypatch.setattr("supergrok_zed.cli.shutil.which", lambda name: None)
    assert _resolve_executable() == sys.executable


def test_is_python_interpreter_versioned():
    assert _is_python_interpreter("/usr/bin/python")
    assert _is_python_interpreter("/usr/bin/python3")
    assert _is_python_interpreter("/usr/local/bin/python3.12")
    assert _is_python_interpreter("/home/user/.venv/bin/python3.14")
    assert not _is_python_interpreter("/opt/bin/supergrok-zed")
    assert not _is_python_interpreter("/usr/bin/bash")


def test_plist_python312_uses_module_form(tmp_path):
    env_file = tmp_path / "env"
    logs = tmp_path / "logs"
    exe = "/usr/local/bin/python3.12"
    cmd = _launchagent_bash_command(exe, env_file)
    assert f'exec "{sys.executable}" -m supergrok_zed.cli serve' in cmd
    assert 'exec "/usr/local/bin/python3.12" serve' not in cmd

    plist = _render_launchagent_plist(exe, env_file, logs)
    assert "<key>ProgramArguments</key>" in plist
    assert "-m supergrok_zed.cli serve" in plist
    assert f'source "{env_file}"' in plist


def test_plist_console_script_uses_serve_subcommand(tmp_path):
    env_file = tmp_path / "env"
    logs = tmp_path / "logs"
    exe = "/opt/bin/supergrok-zed"
    cmd = _launchagent_bash_command(exe, env_file)
    assert f'exec "{exe}" serve' in cmd
    assert "-m supergrok_zed.cli" not in cmd

    plist = _render_launchagent_plist(exe, env_file, logs)
    assert f'exec "{exe}" serve' in plist
