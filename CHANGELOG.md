# Changelog

## [1.0.0-alpha] — 2026-07-22

**Windows alpha prerelease** — public preview that **needs testing**; not a stable Windows channel yet.

### Added

- **Windows .NET 8 WinForms tray app** (`SuperGrokZed.Windows/`) with modern home + Settings UI
- **Inno Setup installer** (`SuperGrok-for-Zed-1.0.0-windows-x64-setup.exe`) via `scripts/build-installer.ps1`
- GitHub Actions workflow for the .NET installer on `windows-latest`
- Platform-aware connector paths (`%APPDATA%\SuperGrokZed` on Windows)
- Env-file credential loading (no bash `source` required)
- CLI: `install-windows-task` / `uninstall-windows-task`
- DPAPI-protected secret storage for the Windows app

### Changed

- Windows UI is **.NET-only**; the Python/pystray prototype is retained only for connector bundling

### Release assets

- `SuperGrok-for-Zed-1.0.0-windows-x64-setup.exe` — Windows installer (**alpha / needs testing**)

## [0.1.0] — 2026-07-20

Initial connector, macOS menu bar app, and OAuth dual-auth support.
