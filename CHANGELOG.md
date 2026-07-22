# Changelog

## [1.0.0] — 2026-07-22

### Added

- **Windows tray app** (`SuperGrokZedWindows/`): Start/Stop, API key and OAuth sign-in, settings, Credential Manager secrets, Task Scheduler persistence
- **Windows executable** packaging (PyInstaller onedir + zip) via `scripts/build-exe.ps1`
- GitHub Actions workflow to build Windows artifacts on `windows-latest`
- Platform-aware connector paths (`%APPDATA%\SuperGrokZed` on Windows)
- Env-file credential loading (no bash `source` required)
- CLI: `install-windows-task` / `uninstall-windows-task`

### Release assets

- `SuperGrok-for-Zed-1.0.0-windows-x64.zip` — tray app + bundled connector

## [0.1.0] — 2026-07-20

Initial connector, macOS menu bar app, and OAuth dual-auth support.
