# SuperGrok for Zed — Windows (.NET)

Native **Windows-only** tray application built with **.NET 8 WinForms**.

This replaces the earlier Python/pystray prototype (settings were unreliable on Windows because tkinter and the tray library fight over the UI thread). The local connector is still the Python package under `src/supergrok_zed/`, bundled next to the app.

## Download

`SuperGrok-for-Zed-1.0.0-windows-x64-setup.exe`

> **Alpha.** Published as a GitHub **prerelease**. The Windows app needs broader testing before a stable release — please try it and [open issues](https://github.com/andypduk/supergrok-zed/issues) for bugs or rough edges.

## Build installer (Windows)

Prerequisites: .NET 8 SDK, [uv](https://github.com/astral-sh/uv), [Inno Setup 6](https://jrsoftware.org/isinfo.php).

```powershell
cd SuperGrokZed.Windows
powershell -ExecutionPolicy Bypass -File scripts\build-installer.ps1
```

Output:

- `artifacts\SuperGrok-for-Zed-1.0.0-windows-x64-setup.exe`
- `publish\SuperGrok for Zed.exe` (+ `Resources\connector\`)

CI: [`.github/workflows/windows-dotnet-installer.yml`](../.github/workflows/windows-dotnet-installer.yml)

## Dev run

```powershell
dotnet run --project src\SuperGrokZed.Windows\SuperGrokZed.Windows.csproj -c Debug
```

For Start/Stop to work in dev, either:

1. Run `..\SuperGrokZedWindows\scripts\bundle-connector.ps1` and copy `Resources\connector` next to the build output, or
2. Use a release/installer build that already embeds the connector.

## Features

- System tray icon with Start/Stop and status
- Settings window (Account / General / Models / Advanced / About) — native WinForms
- API key or OAuth (PKCE loopback on `127.0.0.1:56121`)
- Secrets via DPAPI (`%APPDATA%\SuperGrokZed\credentials\`)
- Task Scheduler task `SuperGrokZedConnector` (survives quitting the tray app)
- Full Inno Setup installer (per-user, optional desktop icon + logon autostart)

## Paths

| Path | Purpose |
|------|---------|
| `%APPDATA%\SuperGrokZed\config.toml` | Connector config |
| `%APPDATA%\SuperGrokZed\env` | Active-mode secrets for the connector |
| `%APPDATA%\SuperGrokZed\credentials\` | DPAPI-protected API key / OAuth tokens |
| `%LOCALAPPDATA%\SuperGrokZed\Logs\` | Connector stdout/stderr |
