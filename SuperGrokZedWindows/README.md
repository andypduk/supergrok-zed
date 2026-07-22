# SuperGrok for Zed — Windows

System tray app that controls the local SuperGrok / xAI OpenAI-compatible connector on Windows.

It mirrors the [macOS menu bar app](../SuperGrokZedApp/): API key or OAuth sign-in, settings, Start/Stop, and a **Task Scheduler** task so the connector keeps running after you quit the tray app.

## Prerequisites

- Windows 10/11
- [uv](https://github.com/astral-sh/uv)
- Python 3.12+ (uv can install it) — only needed to *build*; the packaged exe is self-contained

## Windows executable (recommended)

Build a double-clickable tray app (onedir + zip) on Windows:

```powershell
cd SuperGrokZedWindows
powershell -ExecutionPolicy Bypass -File scripts/build-exe.ps1
```

Output:

| Artifact | Path |
|----------|------|
| Exe | `dist/SuperGrok for Zed/SuperGrok for Zed.exe` |
| Zip | `dist/SuperGrok-for-Zed-windows-x64.zip` |

The build also bundles `Resources/connector/` (standalone CPython + connector package) next to the exe so Task Scheduler can run the proxy without a system Python install.

CI: GitHub Actions workflow [`.github/workflows/windows-exe.yml`](../.github/workflows/windows-exe.yml) builds the same artifacts on `windows-latest` (download from the Actions run).

Unzip anywhere and run **SuperGrok for Zed.exe**. Quitting the tray does **not** stop the connector — use **Stop** in the menu.

## Dev run (from source)

From this directory:

```powershell
powershell -ExecutionPolicy Bypass -File scripts/run-dev.ps1
```

Or manually:

```powershell
uv venv .venv
.\.venv\Scripts\Activate.ps1
uv pip install -e ".[dev]"
python -m app
```

## Bundle the connector only

```powershell
powershell -ExecutionPolicy Bypass -File scripts/bundle-connector.ps1
# → Resources/connector/
```

`build-exe.ps1` runs this automatically. Without a bundle, source runs fall back to the current interpreter (dev mode).

## Paths

| Path | Purpose |
|------|---------|
| `%APPDATA%\SuperGrokZed\config.toml` | Host, port, aliases, `auth_mode` |
| `%APPDATA%\SuperGrokZed\env` | Active-mode secrets |
| `%LOCALAPPDATA%\SuperGrokZed\Logs\` | Connector stdout/stderr |
| Task Scheduler: `SuperGrokZedConnector` | Runs at logon; survives tray quit |

## CLI (connector)

```powershell
supergrok-zed init-config
supergrok-zed serve
supergrok-zed install-windows-task
supergrok-zed uninstall-windows-task
```

## Behavior notes

- Quitting the tray app does **not** stop the connector (same as macOS).
- Host is locked to `127.0.0.1` in the UI.
- Secrets use Windows Credential Manager via `keyring`; the env file is still written so the connector can refresh OAuth tokens.
- The packaged exe is **windowed** (no console). Check `%LOCALAPPDATA%\SuperGrokZed\Logs\` if Start fails.
