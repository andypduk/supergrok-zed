# SuperGrok Zed Connector

Local **OpenAI-compatible** HTTP proxy for [Zed](https://zed.dev) (and other clients) that talks to [xAI](https://x.ai) and allows you to use your SuperGrok Plan.

**Author:** [Andy Dennis](https://github.com/andypduk)  
**License:** [MIT](LICENSE)

It binds on `127.0.0.1:8787` by default, rewrites model **aliases** (e.g. `supergrok` → `grok-4.5`), injects server-side credentials, and proxies chat completions (streaming and non-streaming) to `https://api.x.ai/v1`.

**Two auth modes** (explicit `auth_mode` in config — only one is active at a time):

| Mode | How | Billing |
|------|-----|---------|
| **`oauth`** | Sign in with xAI in the [Windows tray app](#windows-tray-app) or [Mac menu bar app](#mac-menu-bar-app) (browser OAuth) | SuperGrok / X Premium **subscription** |
| **`api_key`** | `XAI_API_KEY` from [console.x.ai](https://console.x.ai) | **Pay-per-token** developer API |

CLI-only installs use **`api_key`** (default). OAuth sign-in is app-only in this version.

**Prefer a tray UI on Windows?** See [Windows tray app](#windows-tray-app) — download the **v1.0.0-alpha** installer from [Releases](https://github.com/andypduk/supergrok-zed/releases) (**alpha — needs testing**).  
**Prefer a menu bar UI on Mac?** See [Mac menu bar app](#mac-menu-bar-app) below.

## Install

### Windows (alpha — needs testing)

> **Alpha preview.** The Windows app and installer are early builds and need broader testing before a stable release. Please try them and [report issues](https://github.com/andypduk/supergrok-zed/issues).

1. Download **`SuperGrok-for-Zed-1.0.0-windows-x64-setup.exe`** from the [v1.0.0-alpha release](https://github.com/andypduk/supergrok-zed/releases/tag/v1.0.0).
2. Run the installer, then launch **SuperGrok for Zed** from the Start menu.
3. Open **Settings → Account**, add an API key or sign in with SuperGrok, then click **Start**.
4. Point Zed at `http://127.0.0.1:8787/v1` (see [Zed setup](#zed-setup)).

Details: [`SuperGrokZed.Windows/README.md`](SuperGrokZed.Windows/README.md).

### CLI (Python — all platforms)

Requires **Python 3.12+** and [uv](https://github.com/astral-sh/uv).

```bash
cd /path/to/supergrok-zed
uv venv .venv
source .venv/bin/activate   # Windows: .venv\Scripts\Activate.ps1
uv pip install -e ".[dev]"
```

Console script: `supergrok-zed` (also `python -m supergrok_zed`).

## Authentication

### API key mode (default)

Get a key from [https://console.x.ai](https://console.x.ai) and export it:

```bash
export XAI_API_KEY=your_key_here
```

With `auth_mode = "api_key"` (default), `XAI_API_KEY` is **required** for chat proxying (not for `/healthz`). It is never stored in `config.toml`. Client `Authorization` headers are **ignored**.

### OAuth / SuperGrok subscription mode

Set `auth_mode = "oauth"` in `config.toml` and sign in via **SuperGrok for Zed → Settings → Account → Sign in with xAI** (Windows tray or Mac menu bar app). The app stores tokens in **Windows Credential Manager** or **macOS Keychain** and writes:

```bash
XAI_ACCESS_TOKEN=…
XAI_REFRESH_TOKEN=…
XAI_TOKEN_EXPIRES_AT=…
```

to the connector env file (`%APPDATA%\SuperGrokZed\env` on Windows, `~/.config/supergrok-zed/env` on macOS/Linux, mode `0600` where supported). The connector refreshes tokens automatically. CLI cannot start browser OAuth in this version.

**Note:** SuperGrok subscription and developer API keys are **separate** billing. Some subscription tiers may return HTTP 403 on OAuth-backed API calls; fall back to API key mode if that happens.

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

`~/.config/supergrok-zed/config.toml` on macOS/Linux, or `%APPDATA%\SuperGrokZed\config.toml` on Windows (defaults shown):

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
auth_mode = "api_key"   # or "oauth"

[aliases]
supergrok = "grok-4.5"
grok = "grok-4.5"
```

Env overrides (win over the file): `SUPERGROK_ZED_HOST`, `SUPERGROK_ZED_PORT`, `SUPERGROK_ZED_DEFAULT_MODEL`, `SUPERGROK_ZED_UPSTREAM`, `SUPERGROK_ZED_LOG_LEVEL`, `SUPERGROK_ZED_CONFIG`, `SUPERGROK_ZED_ALLOW_REMOTE`, `SUPERGROK_ZED_AUTH_MODE`, `SUPERGROK_ZED_ENV`.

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

Point Zed’s **OpenAI** provider at the connector. **Merge** these keys into the existing root object in `settings.json` — do **not** paste a second top-level `{ ... }` after the file’s closing brace (Zed only loads the first object).

```jsonc
{
  "language_models": {
    "openai": {
      "api_url": "http://127.0.0.1:8787/v1",
      "available_models": [
        {
          "name": "supergrok",
          "display_name": "SuperGrok (local connector)",
          "max_tokens": 128000
        },
        {
          "name": "grok-4.5",
          "display_name": "Grok 4.5 (local connector)",
          "max_tokens": 128000
        }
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

- Start the connector first (`curl http://127.0.0.1:8787/healthz` → `{"status":"ok"}`).
- If the UI requires an API key for the OpenAI provider, use a **dummy** value (e.g. `local`). The connector ignores client keys.
- Select model **`supergrok`** (not `gpt-*`). A default of `gpt-5.4` will not use SuperGrok aliases.
- While `api_url` points at the connector, **all** OpenAI-provider traffic goes to localhost (not ChatGPT cloud). Use Zed’s native **`x_ai`** provider for official xAI console models in parallel, or remove `api_url` to restore cloud OpenAI.

### Coexistence with native xAI

You can keep Zed’s built-in **`x_ai`** provider (e.g. `grok-4.3`, Grok Build) **and** use this connector via the OpenAI provider endpoint. The connector is an optional path for aliases, local logging, and multi-client use — it does not replace or remove native xAI setup.

## Windows tray app

Native **.NET 8 WinForms** tray app under [`SuperGrokZed.Windows/`](SuperGrokZed.Windows/) (Windows-only). It supports **Sign in with xAI** (SuperGrok / X Premium OAuth) or an **API key**, stores secrets with **DPAPI**, edits `%APPDATA%\SuperGrokZed\config.toml`, and starts/stops a **Task Scheduler** task that runs a **bundled** Python connector.

> The older Python/pystray prototype under `SuperGrokZedWindows/` is kept only for the connector bundle script used by the installer. Use the .NET app for day-to-day use — its Settings window is a real WinForms UI (the Python tray Settings path was unreliable on Windows).

### Download (v1.0.0-alpha)

> **Alpha.** This Windows build is a preview and **needs testing**. It is marked as a prerelease on GitHub.

Get the installer from GitHub Releases:

- **[SuperGrok-for-Zed-1.0.0-windows-x64-setup.exe](https://github.com/andypduk/supergrok-zed/releases/tag/v1.0.0)** (prerelease / alpha)

Or build locally on Windows:

```powershell
cd SuperGrokZed.Windows
powershell -ExecutionPolicy Bypass -File scripts\build-installer.ps1
# → artifacts\SuperGrok-for-Zed-1.0.0-windows-x64-setup.exe
```

### Prerequisites (dev / build)

- **Windows 10/11 x64**
- [.NET 8 SDK](https://dotnet.microsoft.com/download)
- [uv](https://github.com/astral-sh/uv) (bundles the Python connector)
- [Inno Setup 6](https://jrsoftware.org/isinfo.php) (installer)

### Run after install

1. Start **SuperGrok for Zed** from the Start menu (tray icon).
2. Right-click the tray icon → **Settings…** → **Account**.
   - **Subscription (OAuth):** Sign in with xAI… → complete browser login.
   - **API key:** paste your key from [console.x.ai](https://console.x.ai) → Save.
3. Click **Start**. Status should become **Connected**.
4. Verify: `curl http://127.0.0.1:8787/healthz` → `{"status":"ok"}`.

### Paths (Windows)

| Path | Purpose |
|------|---------|
| `%APPDATA%\SuperGrokZed\config.toml` | Host, port, aliases, timeouts, `auth_mode` |
| `%APPDATA%\SuperGrokZed\env` | Active-mode secrets for the connector |
| `%APPDATA%\SuperGrokZed\credentials\` | DPAPI-protected API key / OAuth tokens |
| `%LOCALAPPDATA%\SuperGrokZed\Logs\` | Connector stdout/stderr |
| Task Scheduler: `SuperGrokZedConnector` | Logon + restart-on-failure |

**Quitting the tray app does not stop the connector.** Use **Stop** (or uninstall, which removes the task).

See [`SuperGrokZed.Windows/README.md`](SuperGrokZed.Windows/README.md) for details.

## Mac menu bar app

Native **SuperGrok for Zed** menu bar app (`LSUIElement`) under [`SuperGrokZedApp/`](SuperGrokZedApp/). It supports **Sign in with xAI** (SuperGrok / X Premium OAuth) or an **API key**, stores secrets in **Keychain**, edits `~/.config/supergrok-zed/config.toml`, and starts/stops a **LaunchAgent** that runs a **bundled** Python connector from the app’s Resources.

### Prerequisites

- **macOS 14+**
- **Xcode 16+** (command-line tools + full Xcode app for GUI run)
- [**uv**](https://github.com/astral-sh/uv) (for bundling the connector)
- [**XcodeGen**](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

### Build and run

From the repo root:

```bash
# 1. Bundle the Python connector into app Resources (required before Run)
./scripts/bundle-connector.sh
# → SuperGrokZedApp/SuperGrokZedApp/Resources/connector/

# 2. Generate the Xcode project and open it
cd SuperGrokZedApp
xcodegen generate
open SuperGrokZedApp.xcodeproj
```

In Xcode, select the **SuperGrokZedApp** scheme (macOS) and **Run**.

1. Click the menu bar icon → **Settings…** → **Account**.
   - **Subscription (OAuth):** choose that mode → **Sign in with xAI…** → complete browser login.
   - **API key:** paste your key from [console.x.ai](https://console.x.ai) → Save.
2. Click **Start**. Status should become **Connected** (filled bolt icon) once health succeeds.
3. Verify:

```bash
curl -s http://127.0.0.1:8787/healthz
# {"status":"ok"}
```

### Zed settings

Use **Copy Zed settings snippet** in the popover and **merge** the keys into your existing `settings.json` root object (never as a second JSON document). Select model **`supergrok`**.

If Zed asks for an OpenAI API key, use a **dummy** value (e.g. `local`); the connector uses only the server-side credential for the active mode.

### Logs and config

| Path | Purpose |
|------|---------|
| `~/Library/Logs/supergrok-zed/stdout.log` | Connector stdout |
| `~/Library/Logs/supergrok-zed/stderr.log` | Connector stderr |
| `~/.config/supergrok-zed/config.toml` | Host, port, aliases, timeouts, `auth_mode` |
| `~/.config/supergrok-zed/env` | Active-mode secrets only (`XAI_API_KEY` **or** OAuth tokens; mode `0600`) |
| `~/Library/LaunchAgents/com.supergrok.zed.connector.plist` | LaunchAgent |

Advanced Settings can **Reveal in Finder** the config and logs directories.

### Behavior notes

- **Quitting the app does not stop the connector.** The LaunchAgent keeps serving until you click **Stop** (or unload the agent).
- Menu bar icons are **template** SF Symbols; filled bolt = healthy `/healthz`.
- App Sandbox is **off** for MVP (local LaunchAgent + Keychain + loopback HTTP).
- Bundle ID: `com.andypduk.supergrok-zed`; agent label: `com.supergrok.zed.connector`.
- **Host is locked to `127.0.0.1` in the app UI** (Advanced Settings). Remote bind (`0.0.0.0` / `::`) is only available via the CLI with `SUPERGROK_ZED_ALLOW_REMOTE=1`.
- LaunchAgent runs `bin/python3 -m supergrok_zed serve` (not console-script shebangs).

### Bundled connector portability

`scripts/bundle-connector.sh` installs a **standalone CPython** into `Resources/connector/python/` and a **relocatable venv** whose `bin/python3` is a **relative** symlink into that tree. The Xcode post-build phase copies the whole tree into the `.app` with symlinks preserved (`cp -R -P`).

**Residual limitations (not fully offline-portable as a cross-machine artifact):**

- Bundle is built for the **build machine architecture** (e.g. arm64). Shipping to Intel Macs requires a separate build.
- Native wheels (e.g. `pydantic-core`, `uvloop`) are platform-specific; rebuild on the target arch.
- First-time bundling needs **network** (uv downloads CPython + PyPI packages). After that, the `.app` carries its own interpreter + site-packages.
- `pyvenv.cfg` `home=` may still hold an absolute path from the build tree; runtime uses the relative `bin/python3` symlink, which is what matters for LaunchAgent.

### Automated checks

```bash
# Python connector tests
pytest -q

# Swift unit tests
cd SuperGrokZedApp && xcodegen generate
xcodebuild test -scheme SuperGrokZedApp -destination 'platform=macOS'
```

### Manual smoke checklist

With an API key available:

1. Run the app from Xcode.
2. Save the API key in Settings → Account.
3. **Start** → icon filled / **Connected**.
4. `curl -s http://127.0.0.1:8787/healthz` → `{"status":"ok"}`.
5. **Quit** the app → curl still succeeds (service keeps running).
6. Relaunch the app → status **Connected**.
7. **Stop** → curl fails (connection refused / not ok).

Without a key: confirm **Stopped** UI, open Settings, and that `Resources/connector/bin/supergrok-zed` (or `bin/python3`) exists after `./scripts/bundle-connector.sh`.

## LaunchAgent (macOS CLI)

Run the connector at login with launchd (CLI alternative to the menu bar app).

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
- Do not commit `XAI_API_KEY`. Prefer `chmod 600` on the env file (POSIX) or keep secrets in Credential Manager / Keychain via the apps.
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
| `supergrok-zed install-windows-task` | Install Windows Task Scheduler task |
| `supergrok-zed uninstall-windows-task` | Remove Windows Task Scheduler task |

## Endpoints

| Method | Path | Notes |
|--------|------|--------|
| `GET` | `/healthz` | Liveness; no upstream call |
| `GET` | `/v1/models` | Local catalog (aliases + known models) |
| `POST` | `/v1/chat/completions` | Proxy to xAI; supports `stream` |

## License

See repository metadata / project policy as applicable.


## Release

Published builds are attached to [GitHub Releases](https://github.com/andypduk/supergrok-zed/releases).

### Windows — v1.0.0-alpha (.NET installer)

| Asset | Description |
|-------|-------------|
| `SuperGrok-for-Zed-1.0.0-windows-x64-setup.exe` | Inno Setup installer (self-contained .NET tray app + bundled Python connector) — **alpha / needs testing** |

Published as a **GitHub prerelease**. Not yet a stable Windows channel.

Build locally on Windows:

```powershell
cd SuperGrokZed.Windows
powershell -ExecutionPolicy Bypass -File scripts\build-installer.ps1
```

CI: [`.github/workflows/windows-dotnet-installer.yml`](.github/workflows/windows-dotnet-installer.yml) on `windows-latest`.

### macOS — Developer ID + notarized DMG

Prerequisites: Developer ID Application cert (team `9QT6FF55Y2`), `create-dmg`, and a notarytool keychain profile (e.g. `PandyGig`).

```bash
cd SuperGrokZedApp
./build.sh                         # archive, deep-sign (app + nested Python)
./notarize.sh --profile PandyGig    # notarytool + staple + create DMG
```

Outputs:

- App: `SuperGrokZedApp/build/Export/SuperGrok for Zed.app`
- DMG: `SuperGrokZedApp/build/SuperGrok-for-Zed.dmg`

Optional: `./create-dmg.sh` alone if the app is already stapled.

## Author & license

**Author:** Andy Dennis ([@andypduk](https://github.com/andypduk))

This project is released under the [MIT License](LICENSE). Copyright © 2026 Andy Dennis.
