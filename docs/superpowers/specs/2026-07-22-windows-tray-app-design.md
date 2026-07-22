# SuperGrok for Zed — Windows Tray App Design Spec

**Date:** 2026-07-22  
**Status:** Implemented  
**Repo:** `andypduk/supergrok-zed`  
**Related:** macOS menu bar app `docs/superpowers/specs/2026-07-20-macos-menubar-app-design.md`, OAuth `docs/superpowers/specs/2026-07-20-supergrok-oauth-design.md`

## 1. Purpose

Ship a native-feeling **Windows system tray app** that mirrors the macOS menu bar experience:

- Lives in the notification area (system tray)
- Stores an **xAI API key** or **OAuth session** securely (Credential Manager via `keyring`)
- Edits `config.toml`, starts/stops the local connector, and shows Connected when `/healthz` is healthy
- Keeps the connector running after the tray app quits (Task Scheduler, LaunchAgent equivalent)
- Reuses the existing Python OpenAI-compatible connector (not a rewrite)

## 2. Decisions (locked)

| Decision | Choice |
|----------|--------|
| UI stack | **.NET 8 WinForms** (Windows-only); Python/pystray prototype deprecated for Settings reliability |
| Repo layout | `SuperGrokZed.Windows/` (app) + `SuperGrokZedWindows/scripts/bundle-connector.ps1` (connector bundle) |
| Packaging | Inno Setup installer (`*-windows-x64-setup.exe`), self-contained .NET publish |
| Secrets | DPAPI-protected files under `%APPDATA%\SuperGrokZed\credentials\` |
| Service lifecycle | Per-user **Task Scheduler** task (`SuperGrokZedConnector`), RunAtLogon + restart on failure |
| Secrets | Windows Credential Manager via `keyring`; env file still written for connector refresh path |
| Config path (Windows) | `%APPDATA%\SuperGrokZed\config.toml` and `env` |
| Logs (Windows) | `%LOCALAPPDATA%\SuperGrokZed\Logs\` |
| Bundled runtime | Windows CPython + venv under app `Resources\connector\` (PowerShell bundle script) |
| Host bind in UI | Locked to `127.0.0.1` (same as macOS app) |

## 3. Non-goals (MVP)

- Windows Service (admin) install — Task Scheduler is enough for LaunchAgent parity
- MSIX / Store packaging (installer can come later; PowerShell / zip + run is fine for MVP)
- Pure C# / WinUI rewrite
- Automatically editing Zed `settings.json` (Copy snippet only)
- Auto-update

## 4. Product identity

| Item | Value |
|------|--------|
| Display name | SuperGrok for Zed |
| Task name | `SuperGrokZedConnector` |
| Credential service | `com.andypduk.supergrok-zed` |
| Package / module | `supergrok_zed_windows` under `SuperGrokZedWindows/` |

## 5. Architecture

```
┌──────────────────────────────────────────────────┐
│  SuperGrok for Zed (Python tray + tkinter)       │
│  • System tray menu                              │
│  • Settings window (Account / General / …)       │
│  • ServiceStore, ServiceController               │
│  • CredentialStore (keyring), ConfigStore        │
│  • XAIOAuthClient (PKCE + HttpListener loopback) │
└────────────────────┬─────────────────────────────┘
                     │ write Task XML + env file
                     │ schtasks create / delete
                     ▼
┌──────────────────────────────────────────────────┐
│  Task Scheduler: SuperGrokZedConnector           │
│  Program: bundled python.exe -m supergrok_zed    │
│  serve → OpenAI-compatible API                   │
└────────────────────┬─────────────────────────────┘
                     ▼
              http://127.0.0.1:8787
```

### Python connector changes (shared)

- Platform-aware default config/env/log directories
- Optional load of env file when process env lacks credentials (helps Windows without bash `source`)
- CLI: `install-windows-task` / `uninstall-windows-task` (no-op / clear error on non-Windows)
- Guard `install-launchagent` on non-macOS
- Best-effort file permission hardening (`chmod` on POSIX only)

## 6. Feature parity

Must-have (MVP): tray status, Start/Stop, health poll, adopt running connector, API key + OAuth modes, Credential Manager, config editing, copy base URL / Zed snippet, reveal folders in Explorer, Task Scheduler persistence, bundled connector layout + PowerShell scripts, sleep/wake recovery best-effort via periodic health + restart.

## 7. Success criteria

- On Windows: Start → Connected → `/healthz` ok; Quit tray → connector still up; Stop → down
- OAuth PKCE loopback on `127.0.0.1:56121` works
- Linux CI: Python connector tests + Windows app unit tests for paths/TOML/task XML/OAuth parse pass without a GUI
- Windows CI / local: `scripts/build-exe.ps1` produces `dist/SuperGrok for Zed/SuperGrok for Zed.exe` plus zip, with `Resources/connector` beside the exe

## 8. Windows executable packaging

| Decision | Choice |
|----------|--------|
| Packager | PyInstaller 6 (onedir, windowed) |
| Build script | `SuperGrokZedWindows/scripts/build-exe.ps1` |
| Spec | `SuperGrokZedWindows/SuperGrokZed.spec` |
| Connector | Copied next to the exe under `Resources/connector/` (not inside `_internal`) so Task Scheduler paths stay stable |
| CI | `.github/workflows/windows-exe.yml` on `windows-latest` uploads zip + onedir artifacts |

Frozen path resolution: `app/runtime_paths.py` uses `sys.executable`’s directory when `sys.frozen` is set.
