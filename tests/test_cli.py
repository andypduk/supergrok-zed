from pathlib import Path

from supergrok_zed.cli import init_config, DEFAULT_CONFIG_TOML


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
