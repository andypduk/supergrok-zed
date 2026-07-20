# SuperGrok Zed Connector

Local **OpenAI-compatible** HTTP proxy for [Zed](https://zed.dev) (and other clients) that talks to [xAI](https://x.ai) with your `XAI_API_KEY`.

> **Mac menu bar app:** scaffold lives in [`SuperGrokZedApp/`](SuperGrokZedApp/) (build with XcodeGen + `xcodebuild`; docs in Task 9).

It binds on `127.0.0.1:8787` by default, rewrites model **aliases** (e.g. `supergrok` → `grok-4.5`), injects the server-side API key, and proxies chat completions (streaming and non-streaming) to `https://api.x.ai/v1`.

This is a smart local connector — not SuperGrok browser/session auth, and not a multi-provider gateway.

## Install

Requires **Python 3.12+** and [uv](https://github.com/astral-sh/uv).

```bash
cd /path/to/supergrok-zed
uv venv .venv
source .venv/bin/activate
uv pip install -e ".[dev]"
```

Console script: `supergrok-zed` (also `python -m supergrok_zed`).

## API key

Get a key from [https://console.x.ai](https://console.x.ai) and export it in your shell:

```bash
export XAI_API_KEY=your_key_here
```

`XAI_API_KEY` is **required** for chat proxying (not for `/healthz`). It is never stored in `config.toml`. Client `Authorization` headers are **ignored**; only the server-side env key is sent upstream.

## Configure and run

Write a default config (only if missing):

```bash
supergrok-zed init-config
# → ~/.config/supergrok-zed/config.toml
```

Start the server:

```bash
supergrok-zed serve
# listens on http://127.0.0.1:8787
```

### Optional config

`~/.config/supergrok-zed/config.toml` (defaults shown):

```toml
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
```

Env overrides (win over the file): `SUPERGROK_ZED_HOST`, `SUPERGROK_ZED_PORT`, `SUPERGROK_ZED_DEFAULT_MODEL`, `SUPERGROK_ZED_UPSTREAM`, `SUPERGROK_ZED_LOG_LEVEL`, `SUPERGROK_ZED_CONFIG`, `SUPERGROK_ZED_ALLOW_REMOTE`.

## Smoke with curl

Health (no API key needed):

```bash
curl -s http://127.0.0.1:8787/healthz
# {"status":"ok"}
```

Models catalog:

```bash
curl -s http://127.0.0.1:8787/v1/models | python -m json.tool
```

Non-streaming chat (requires `XAI_API_KEY` in the connector process env):

```bash
curl -s http://127.0.0.1:8787/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{
    "model": "supergrok",
    "messages": [{"role": "user", "content": "Say hi in one word."}]
  }'
```

Streaming:

```bash
curl -sN http://127.0.0.1:8787/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{
    "model": "supergrok",
    "stream": true,
    "messages": [{"role": "user", "content": "Count to three."}]
  }'
```

Any client `Authorization` header is ignored; the key must be set on the server.

## Zed setup

Point Zed’s **OpenAI-compatible** provider at the connector. In Zed settings (`settings.json`), something like:

```json
{
  "language_models": {
    "openai": {
      "api_url": "http://127.0.0.1:8787/v1",
      "available_models": [
        { "name": "supergrok", "max_tokens": 128000 },
        { "name": "grok-4.5", "max_tokens": 128000 }
      ]
    }
  },
  "agent": {
    "default_model": {
      "provider": "openai",
      "model": "supergrok"
    }
  }
}
```

- If the UI requires an API key for the OpenAI provider, use a **dummy** value (e.g. `local`). The connector does not use client keys.
- Exact schema can vary slightly by Zed version; use the Agent / language model settings UI if preferred.

### Coexistence with native xAI

You can keep Zed’s built-in **`x_ai`** provider (e.g. `grok-4.3`, Grok Build) **and** use this connector via the OpenAI-compatible endpoint. The connector is an optional path for aliases, local logging, and multi-client use — it does not replace or remove native xAI setup.

## LaunchAgent (macOS)

Run the connector at login with launchd.

1. Create an env file (mode `600`) with your key:

```bash
mkdir -p ~/.config/supergrok-zed
cat > ~/.config/supergrok-zed/env <<'EOF'
XAI_API_KEY=your_key_here
EOF
chmod 600 ~/.config/supergrok-zed/env
```

2. Install and load the agent (resolves the `supergrok-zed` binary, writes a real plist):

```bash
supergrok-zed install-launchagent
# → ~/Library/LaunchAgents/com.supergrok.zed.connector.plist
```

3. Check logs and health:

```bash
curl -s http://127.0.0.1:8787/healthz
tail -f ~/Library/Logs/supergrok-zed/stdout.log
# stderr: ~/Library/Logs/supergrok-zed/stderr.log
```

Remove:

```bash
supergrok-zed uninstall-launchagent
```

A checked-in **reference** template lives at [`launchd/com.supergrok.zed.connector.plist.template`](launchd/com.supergrok.zed.connector.plist.template). Placeholders (`SUPERGROK_ZED_BIN`, `HOME_LIBRARY_LOGS`) are filled by `install-launchagent` with absolute paths. The bash wrapper sources `~/.config/supergrok-zed/env` so rotating the key does not require rewriting the plist.

## Security

- **Localhost only** by default (`127.0.0.1`). Binding `0.0.0.0` / `::` is refused unless `SUPERGROK_ZED_ALLOW_REMOTE=1`.
- No connector auth in MVP — anyone who can reach the bind address can use your upstream key. Keep it on loopback.
- Do not commit `XAI_API_KEY`. Prefer `chmod 600` on `~/.config/supergrok-zed/env`.
- `log_prompts` defaults to `false`; API keys are never logged.

## Tests

Offline unit/integration tests (mocked upstream):

```bash
source .venv/bin/activate   # if not already
pytest
# or: uv run pytest
```

## CLI reference

| Command | Description |
|---------|-------------|
| `supergrok-zed serve` | Run the connector |
| `supergrok-zed init-config` | Write default `config.toml` if missing |
| `supergrok-zed install-launchagent` | Install/load macOS LaunchAgent |
| `supergrok-zed uninstall-launchagent` | Unload and remove LaunchAgent |

## Endpoints

| Method | Path | Notes |
|--------|------|--------|
| `GET` | `/healthz` | Liveness; no upstream call |
| `GET` | `/v1/models` | Local catalog (aliases + known models) |
| `POST` | `/v1/chat/completions` | Proxy to xAI; supports `stream` |

## License

See repository metadata / project policy as applicable.
