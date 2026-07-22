from pathlib import Path

from supergrok_zed.envfile import load_env_file, parse_env_file, unquote_env_value
from supergrok_zed.paths import default_config_dir, default_logs_dir, is_windows
from supergrok_zed.windows_task import build_cmd_arguments, render_task_xml, resolve_serve_command


def test_unquote_bash_single():
    assert unquote_env_value("'hello'") == "hello"
    assert unquote_env_value("'it'\\''s'") == "it's"


def test_parse_env_file_roundtrip(tmp_path: Path):
    path = tmp_path / "env"
    path.write_text(
        "XAI_API_KEY='secret-key'\n"
        "export XAI_ACCESS_TOKEN='tok'\n"
        "# comment\n"
        "XAI_TOKEN_EXPIRES_AT='1710000000'\n",
        encoding="utf-8",
    )
    data = load_env_file(path)
    assert data["XAI_API_KEY"] == "secret-key"
    assert data["XAI_ACCESS_TOKEN"] == "tok"
    assert data["XAI_TOKEN_EXPIRES_AT"] == "1710000000"


def test_parse_env_file_empty_lines():
    assert parse_env_file("") == {}
    assert parse_env_file("# only\n") == {}


def test_default_paths_unix_shape(monkeypatch):
    if is_windows():
        return
    monkeypatch.delenv("XDG_STATE_HOME", raising=False)
    assert default_config_dir().name == "supergrok-zed"
    assert "supergrok-zed" in str(default_logs_dir())


def test_default_paths_windows_shape(monkeypatch):
    monkeypatch.setenv("APPDATA", r"C:\Users\test\AppData\Roaming")
    monkeypatch.setenv("LOCALAPPDATA", r"C:\Users\test\AppData\Local")
    monkeypatch.setattr("supergrok_zed.paths.is_windows", lambda: True)
    from supergrok_zed import paths as paths_mod

    cfg = paths_mod.default_config_dir()
    logs = paths_mod.default_logs_dir()
    assert cfg.name == "SuperGrokZed"
    assert "AppData" in str(cfg) and "Roaming" in str(cfg)
    assert logs.name == "Logs"
    assert "SuperGrokZed" in str(logs)


def test_resolve_serve_command_python():
    exe, args = resolve_serve_command(r"C:\Python\python.exe")
    assert exe.endswith("python.exe")
    assert args == ["-m", "supergrok_zed", "serve"]


def test_resolve_serve_command_console_script():
    exe, args = resolve_serve_command(r"C:\bin\supergrok-zed.exe")
    assert args == ["serve"]


def test_render_task_xml_contains_logon_and_cmd(tmp_path: Path):
    xml = render_task_xml(
        executable=r"C:\app\Scripts\python.exe",
        arguments=["-m", "supergrok_zed", "serve"],
        env_file=tmp_path / "env",
        logs_dir=tmp_path / "Logs",
        host="127.0.0.1",
        port=8787,
    )
    assert "LogonTrigger" in xml
    assert "SuperGrokZedConnector" in xml
    assert "cmd.exe" in xml
    assert "SUPERGROK_ZED_HOST" in xml
    assert "supergrok_zed" in xml
    assert "stdout.log" in xml


def test_build_cmd_arguments_quotes_spaces(tmp_path: Path):
    args = build_cmd_arguments(
        executable=r"C:\Program Files\app\python.exe",
        arguments=["-m", "supergrok_zed", "serve"],
        env_file=tmp_path / "env file",
        logs_dir=tmp_path / "Logs",
    )
    assert '"C:\\Program Files\\app\\python.exe"' in args
    assert "SUPERGROK_ZED_PORT=" in args
