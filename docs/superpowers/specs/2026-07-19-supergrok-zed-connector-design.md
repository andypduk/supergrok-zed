# SuperGrok Zed Connector — Design Spec

**Date:** 2026-07-19  
**Status:** Approved (design dialogue); pending user review of this document  
**Project root:** `/Users/andy/Development/supergrok-zed`

## 1. Purpose

A local **OpenAI-compatible** HTTP service that Zed (and other clients) call on `127.0.0.1`. The connector:

- Authenticates to xAI using `XAI_API_KEY` (console.x.ai)
- Proxies chat completions (streaming and non-streaming) to `https://api.x.ai/v1`
- Rewrites **model aliases** (e.g. `supergrok` → `grok-4.5`)
- Applies **default model**, **timeouts**, and **limited retries**
- Emits **structured request logs** (prompts off by default)

This is a **smart connector**, not a full multi-provider gateway and not SuperGrok browser/session auth.

## 2. Non-goals (MVP)

- SuperGrok consumer/session reverse-engineering
- Multi-provider routing (OpenAI, Anthropic, etc.)
- Cost dashboards or web UI
- Patching or forking Zed
- Anthropic-compatible API shim
- Embeddings or image endpoints

## 3. Architecture

```
Zed / clients
    │  OpenAI-compatible HTTP
    ▼
http://127.0.0.1:8787/v1/...
    │
    ▼
SuperGrok Zed Connector (FastAPI + uvicorn)
    ├─ load config (toml + env)
    ├─ resolve model alias / default
    ├─ inject Authorization: Bearer $XAI_API_KEY
    ├─ timeouts + retries (pre-stream only)
    ├─ structured logging
    └─ stream or buffer proxy
         │
         ▼
https://api.x.ai/v1/...
```

**Approach:** OpenAI-shaped app layer (explicit routes), not a blind reverse proxy and not LiteLLM.

## 4. Tech stack

| Piece | Choice |
|-------|--------|
| Language | Python 3.12+ |
| Framework | FastAPI |
| Server | uvicorn |
| HTTP client | httpx (async, streaming) |
| Packaging | uv + `pyproject.toml` |
| CLI entry | `supergrok-zed` |
| Tests | pytest + httpx ASGI / respx (or httpx mock) |
| Launch | CLI + optional macOS LaunchAgent |

## 5. Endpoints (MVP)

| Method | Path | Behavior |
|--------|------|----------|
| `GET` | `/healthz` | Liveness; no upstream call; `{"status":"ok"}` |
| `GET` | `/v1/models` | List configured catalog models including aliases as first-class model ids |
| `POST` | `/v1/chat/completions` | Proxy to xAI `/v1/chat/completions`; support `stream: true` (SSE) and `stream: false` |

**Auth to connector (MVP):** none (localhost-only bind). Upstream auth is always the server-side `XAI_API_KEY`. Client may send any `Authorization` header; connector **ignores client keys** and uses env key only (document this clearly).

### 5.1 Chat completions behavior

1. Parse JSON body.
2. If `model` missing or empty, set `model` to `default_model` from config.
3. Resolve aliases: if `model` is a key in `[aliases]`, replace with target model id.
4. Forward body to `{upstream}/chat/completions` with headers:
   - `Authorization: Bearer {XAI_API_KEY}`
   - `Content-Type: application/json`
   - `Accept` appropriate for stream vs non-stream
5. Non-stream: return upstream status + JSON body.
6. Stream: pipe response body as SSE/chunked without buffering the full completion; preserve upstream `Content-Type` when possible.
7. Log after completion (or on error): method, path, requested model, resolved model, status, latency_ms, optional usage fields from JSON if present and non-stream.

### 5.2 Retries

- Retry only when **no response body has been sent to the client**.
- Retry on: connection errors, timeouts before headers, HTTP 429, 502, 503, 504.
- Do **not** retry after streaming has started or after a successful status with a body.
- `max_retries` from config (default `2`) means up to 2 retries after the first attempt (3 attempts total) unless specified otherwise — implement as **total attempts = 1 + max_retries**.
- Exponential backoff with jitter: base 0.5s, cap 8s.

### 5.3 Errors

| Condition | Client sees |
|-----------|-------------|
| Missing/empty `XAI_API_KEY` | `401` JSON `{"error":{"message":"XAI_API_KEY is not set","type":"auth_error"}}` before any upstream call |
| Upstream error | Same status code; body forwarded when possible; otherwise wrapped OpenAI-like error object |
| Invalid JSON body | `400` with clear message |

## 6. Configuration

### 6.1 File

Path: `~/.config/supergrok-zed/config.toml` (create on first install with defaults if missing — optional convenience; CLI may also generate via `supergrok-zed init-config`).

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

### 6.2 Environment overrides

| Variable | Effect |
|----------|--------|
| `XAI_API_KEY` | Required for proxying (not for `/healthz`) |
| `SUPERGROK_ZED_HOST` | Bind host |
| `SUPERGROK_ZED_PORT` | Bind port |
| `SUPERGROK_ZED_DEFAULT_MODEL` | Default model id |
| `SUPERGROK_ZED_UPSTREAM` | Upstream base URL |
| `SUPERGROK_ZED_LOG_LEVEL` | Log level |
| `SUPERGROK_ZED_CONFIG` | Alternate path to config.toml |

Precedence: **env overrides file** for overlapping keys. `XAI_API_KEY` is env-only (never stored in config.toml).

### 6.3 Secrets

- Never log `XAI_API_KEY` or `Authorization` values.
- Never write the key into Zed `settings.json` examples as a literal secret; document env / Agent settings UI only.
- LaunchAgent loads key from `~/.config/supergrok-zed/env` (gitignored pattern; mode 600 recommended), e.g. `XAI_API_KEY=...`.

## 7. Project layout

```
supergrok-zed/
  pyproject.toml
  README.md
  .gitignore
  docs/superpowers/specs/2026-07-19-supergrok-zed-connector-design.md
  docs/superpowers/plans/          # implementation plan (later)
  src/supergrok_zed/
    __init__.py
    cli.py                 # serve, init-config, install-launchagent, uninstall-launchagent
    app.py                 # FastAPI routes
    config.py              # load toml + env → Settings
    proxy.py               # upstream client, stream, retries
    models.py              # alias resolution + models catalog
    logging_setup.py       # structured logging setup
  launchd/
    com.supergrok.zed.connector.plist.template
  tests/
    test_aliases.py
    test_config.py
    test_chat_proxy.py
    test_health.py
```

## 8. CLI

| Command | Behavior |
|---------|----------|
| `supergrok-zed serve` | Start uvicorn with loaded config |
| `supergrok-zed init-config` | Write default `config.toml` if absent |
| `supergrok-zed install-launchagent` | Render plist, install to `~/Library/LaunchAgents/`, `launchctl bootstrap`/`load` |
| `supergrok-zed uninstall-launchagent` | Unload and remove plist |

Default serve bind: config host/port (`127.0.0.1:8787`).

## 9. LaunchAgent

- Label: `com.supergrok.zed.connector`
- `RunAtLoad` + `KeepAlive`
- Program: absolute path to `supergrok-zed` (or `uv run --directory <project> supergrok-zed serve` if installed via uv tool/path documented in README)
- Environment: source-style file `~/.config/supergrok-zed/env` loaded into plist `EnvironmentVariables` or wrapped by a small shell runner — prefer explicit `EnvironmentVariables` with key from install step reading the env file, or a `ProgramArguments` wrapper script that exports then execs. Simplest robust MVP: install script writes plist with `EnvironmentVariables` dict containing `XAI_API_KEY` from the env file at install time **or** `ProgramArguments` = `["/bin/bash", "-lc", "set -a; source ~/.config/supergrok-zed/env; set +a; exec supergrok-zed serve"]` after verifying paths. Prefer bash wrapper so key rotation does not require reinstalling the plist.
- Logs: `~/Library/Logs/supergrok-zed/stdout.log` and `stderr.log`

## 10. Zed integration (documentation)

Document an OpenAI-compatible provider pointing at the connector. Verify exact schema against the user's installed Zed at implementation time. Intended shape:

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

**Coexistence:** User already has native `x_ai` + `grok-4.3` and `grok-build` agent server. The connector is an **optional alternate path** for aliases, logging, and multi-client use. Docs must not remove native xAI setup; show both.

**Note:** Zed may require an API key field even for local proxies; document using a dummy value (e.g. `local`) if the UI requires it, since the connector ignores client keys.

## 11. Models catalog (MVP)

`/v1/models` returns OpenAI-style list objects. Include:

- Every alias name as a model `id`
- Every unique target model id from aliases + `default_model`
- A small static list of known Grok chat models for discoverability (update when implementing from live [xAI models docs](https://docs.x.ai/developers/models)): at minimum `grok-4.5` and whatever current coding/flagship ids are confirmed at implement time.

Do not call xAI for the catalog in MVP (works offline; stable for Zed dropdown). Optional later: merge with upstream `/v1/models`.

## 12. Logging

- Library: stdlib `logging` with JSON-ish one-line messages or key=value; level from config.
- Default fields: `ts`, `level`, `event`, `method`, `path`, `model_in`, `model_out`, `status`, `latency_ms`.
- `log_prompts=false` (default): never log messages content.
- `log_prompts=true`: log truncated prompt metadata only if needed later; still no API keys. MVP may implement the flag as a no-op guard that only enables message content when true — prefer still truncating heavily.

## 13. Security

- Default bind `127.0.0.1` only.
- No CORS open to world needed for local Zed.
- Refuse to start with a warning if host is `0.0.0.0` unless `SUPERGROK_ZED_ALLOW_REMOTE=1` (safety rail).
- Config file and env file permissions: document `chmod 600` for env file.

## 14. Testing

| Test | Asserts |
|------|---------|
| `test_health` | `GET /healthz` → 200 |
| `test_aliases` | alias map resolves; unknown model passes through |
| `test_default_model` | missing model field gets default |
| `test_missing_api_key` | chat without key → 401 local error |
| `test_chat_non_stream` | mocked upstream 200 JSON returned |
| `test_chat_stream` | mocked upstream SSE chunks streamed to client |
| `test_retry_429` | 429 then 200 succeeds within max_retries |
| `test_config_env_override` | env port overrides toml |

All tests offline; mock upstream with respx or httpx mock transport.

## 15. Success criteria

1. `supergrok-zed serve` listens on `127.0.0.1:8787`.
2. `GET /healthz` returns 200.
3. With valid `XAI_API_KEY`, non-stream and stream chat completions succeed against real xAI (manual smoke).
4. Model `supergrok` resolves to configured target.
5. Zed Agent can complete a turn using the OpenAI-compatible provider pointed at the connector (manual).
6. Offline unit tests pass in CI-less local `pytest`.
7. LaunchAgent install starts the service at login; `/healthz` works after reboot/login (manual).

## 16. Implementation order (high level)

1. Package skeleton (`pyproject.toml`, config, health)
2. Alias + models + chat proxy (non-stream) with tests
3. Streaming + retries with tests
4. CLI + README + Zed config section
5. LaunchAgent install/uninstall
6. Manual smoke against xAI + Zed

## 17. Decisions log

| Decision | Choice | Rationale |
|----------|--------|-----------|
| Auth | `XAI_API_KEY` only | Public, stable API; no SuperGrok session hacks |
| Scope | Smart connector | Aliases/logging without LiteLLM weight |
| Stack | Python FastAPI | Fast local tool iteration |
| Runtime | CLI + LaunchAgent | Daily convenience without always requiring manual start |
| Architecture | Explicit OpenAI routes | Testable, clear Zed contract |
| Bind | Localhost default | Avoid accidental LAN exposure of API key proxy |
