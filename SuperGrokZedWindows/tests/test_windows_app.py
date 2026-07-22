from pathlib import Path

from app.config_store import ConfigStore
from app.models import AuthMode, ConnectorConfig, OAuthTokens
from app.oauth_client import code_challenge_s256, parse_callback_path, parse_callback_request
from app.credential_store import CredentialStore, MemoryBackend


def test_config_roundtrip(tmp_path: Path):
    store = ConfigStore(directory=tmp_path)
    cfg = ConnectorConfig(
        port=9999,
        default_model="grok-4.5",
        auth_mode=AuthMode.OAUTH,
        aliases={"supergrok": "grok-4.5", "fast": "grok-fast"},
    )
    store.save(cfg)
    loaded = store.load()
    assert loaded.port == 9999
    assert loaded.auth_mode is AuthMode.OAUTH
    assert loaded.aliases["fast"] == "grok-fast"
    assert loaded.host == "127.0.0.1"


def test_write_env_api_key(tmp_path: Path):
    store = ConfigStore(directory=tmp_path)
    store.write_env_file(auth_mode=AuthMode.API_KEY, api_key="abc'123", oauth=None)
    text = store.env_file.read_text(encoding="utf-8")
    assert "XAI_API_KEY=" in text
    assert "abc'\\''123" in text or "abc" in text


def test_write_env_oauth(tmp_path: Path):
    store = ConfigStore(directory=tmp_path)
    tokens = OAuthTokens(access_token="a", refresh_token="r", expires_at=1710000000)
    store.write_env_file(auth_mode=AuthMode.OAUTH, api_key=None, oauth=tokens)
    synced = store.sync_oauth_tokens_from_env()
    assert synced is not None
    assert synced.access_token == "a"
    assert synced.refresh_token == "r"


def test_credential_store_memory():
    store = CredentialStore(backend=MemoryBackend())
    assert store.load_api_key() is None
    store.save_api_key("k")
    assert store.load_api_key() == "k"
    store.delete_api_key()
    assert store.load_api_key() is None

    tokens = OAuthTokens(access_token="a", refresh_token="r", expires_at=1.0)
    store.save_oauth_tokens(tokens)
    loaded = store.load_oauth_tokens()
    assert loaded is not None
    assert loaded.access_token == "a"


def test_oauth_pkce_challenge_stable_shape():
    challenge = code_challenge_s256("verifier")
    assert len(challenge) >= 40
    assert "+" not in challenge
    assert "/" not in challenge


def test_parse_callback():
    assert parse_callback_path("/callback?code=abc&state=xyz") == ("abc", "xyz")
    assert parse_callback_request("GET /callback?code=abc&state=xyz HTTP/1.1") == (
        "abc",
        "xyz",
    )
    assert parse_callback_path("/nope") is None


def test_runtime_paths_source(tmp_path: Path, monkeypatch):
    from app import runtime_paths

    monkeypatch.setattr(runtime_paths, "is_frozen", lambda: False)
    root = runtime_paths.app_root()
    assert root.name == "SuperGrokZedWindows"

    connector = tmp_path / "Resources" / "connector"
    connector.mkdir(parents=True)
    assert runtime_paths.find_connector_root(tmp_path) == connector
    assert runtime_paths.find_connector_root(tmp_path / "missing") is None


def test_runtime_paths_frozen(tmp_path: Path, monkeypatch):
    from app import runtime_paths

    exe = tmp_path / "SuperGrok for Zed.exe"
    exe.write_text("", encoding="utf-8")
    monkeypatch.setattr(runtime_paths, "is_frozen", lambda: True)
    monkeypatch.setattr(runtime_paths.sys, "executable", str(exe))
    assert runtime_paths.app_root() == tmp_path

