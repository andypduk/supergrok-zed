# SuperGrok for Zed — macOS Menu Bar App Design Spec

**Date:** 2026-07-20  
**Status:** Approved (design dialogue)  
**Repo:** `andypduk/supergrok-zed` (`/Users/andy/Development/supergrok-zed`)  
**Related:** Python connector design `docs/superpowers/specs/2026-07-19-supergrok-zed-connector-design.md`

## 1. Purpose

Ship a simple, native **macOS menu bar (tray) app** that:

- Sits in the menu bar only (no Dock icon by default)
- Lets the user enter and store an **xAI API key** in the GUI (Keychain)
- Opens the **website / console** and related links
- Shows **configuration settings** in a proper macOS Settings window
- **Starts and stops** the local SuperGrok Zed connector service
- Shows an **“on” menu-bar icon** when a healthy connection is detected
- Follows Apple HIG and menu-bar graphic conventions (template icons, system fonts/colors)
- Is easy for non-developers to use

The app **controls a bundled runtime** of the existing Python OpenAI-compatible connector (does not reverse-engineer SuperGrok browser auth).

## 2. Decisions (locked)

| Decision | Choice |
|----------|--------|
| Runtime | Bundled Python connector inside the `.app` |
| Menu UI | Popover panel (`MenuBarExtra` window style) |
| Service lifecycle | User **LaunchAgent** (keeps running when app quits) |
| Repo layout | **Same repo** under `SuperGrokZedApp/` |
| Proxy implementation | Reuse Python connector (not a pure-Swift rewrite) |

## 3. Non-goals (MVP)

- App Store sandbox-first distribution (MVP: local / Developer ID path; sandbox may come later)
- Pure Swift reimplementation of the proxy
- Multi-provider routing
- Automatically rewriting the user’s Zed `settings.json` (optional “Copy Zed snippet” is in scope)
- SuperGrok consumer/session reverse-engineering

## 4. Product name & identity

| Item | Value |
|------|--------|
| Display name | SuperGrok for Zed |
| Bundle ID | `com.andypduk.supergrok-zed` |
| LaunchAgent label | `com.supergrok.zed.connector` (aligned with existing CLI) |
| Menu bar | Template icons only; SF Symbols preferred for MVP |

## 5. Architecture

```
┌──────────────────────────────────────────────────┐
│  SuperGrok for Zed (SwiftUI, LSUIElement)        │
│  • MenuBarExtra popover                          │
│  • Settings window (NSWindowController + Form)   │
│  • ServiceStore / AppModel                       │
│  • KeychainStore, ConfigStore, HealthClient      │
│  • ServiceController (LaunchAgent)               │
└────────────────────┬─────────────────────────────┘
                     │ write plist + env (0600)
                     │ launchctl bootstrap / bootout
                     ▼
┌──────────────────────────────────────────────────┐
│  LaunchAgent: com.supergrok.zed.connector        │
│  Program: App Bundle Resources/connector/...     │
│  serve → OpenAI-compatible API                   │
└────────────────────┬─────────────────────────────┘
                     ▼
              http://127.0.0.1:8787
                     ▲
                     │ poll GET /healthz
              HealthClient (app)
```

### 5.1 Swift layers

| Component | Responsibility |
|-----------|----------------|
| `SuperGrokZedApp` | `@main`, `MenuBarExtra`, scene wiring; no business logic |
| `ServiceStore` (`@Observable`) | Status, errors, start/stop actions, health-driven UI state |
| `ServiceController` | Resolve bundled binary, write LaunchAgent plist, `launchctl`, stop/start |
| `HealthClient` | HTTP poll `/healthz` (timeouts, no auth required) |
| `KeychainStore` | Read/write/delete API key only |
| `ConfigStore` | Load/save `~/.config/supergrok-zed/config.toml` fields exposed in UI |
| `PopoverView` | Status, Start/Stop, navigation to settings/links |
| Settings panes | General, Account, Models, Advanced, About |
| `AppActivationPolicy` | Accessory ↔ regular when Settings is open |

### 5.2 Process / packaging

- **Phase 1 (MVP):** `scripts/bundle-connector.sh` builds a self-contained tree under `SuperGrokZedApp/Resources/connector/` using **python-build-standalone** (or equivalent) + `uv pip install` of the local package (or PyInstaller one-folder if simpler on CI).
- App resolves executable as absolute path inside the bundle, e.g.  
  `Bundle.main.resourceURL/connector/bin/supergrok-zed` or  
  `…/connector/bin/python -m supergrok_zed serve`.
- Xcode build phase or Archive precondition runs the bundle script when the tree is missing/stale.
- LaunchAgent is **rewritten on Start** so relocating the `.app` still works after the next Start.

## 6. User interface

### 6.1 Menu bar icon

- Monochrome **template** asset or SF Symbol (e.g. `bolt.horizontal.circle` / `.fill`).
- States:
  - **Stopped / unknown:** outline / default template
  - **Starting:** outline + optional ProgressView in popover only (icon may stay outline)
  - **Connected (healthy):** filled symbol (or same template with app-defined “active” template pair)
  - **Error:** warning symbol optional; primary feedback is popover status text
- Accessibility: label reflects state (“SuperGrok for Zed — Connected”).

### 6.2 Popover (~320×420)

- Header: app name + status pill (`Connected` / `Stopped` / `Starting` / `Error`)
- Primary control: **Start** / **Stop** (or a single power toggle that maps to the same actions)
- Secondary actions:
  - **Settings…**
  - **Open xAI Console** → `https://console.x.ai`
  - **Open GitHub** → `https://github.com/andypduk/supergrok-zed`
  - **Copy base URL** → `http://127.0.0.1:{port}/v1` (port from config)
- Footer: endpoint summary; **Quit SuperGrok for Zed**
- Easy defaults: if no API key, Start is disabled with a clear “Add API key in Settings” message.

### 6.3 Settings window

Native macOS settings pattern:

- `NSWindowController` + `.fullSizeContentView` for modern chrome where available
- `NavigationSplitView` sidebar + detail
- Grouped `Form` panes with `.formStyle(.grouped)`, `.scrollContentBackground(.hidden)` as appropriate

| Tab | Contents |
|-----|----------|
| **General** | Port (default 8787), host fixed to `127.0.0.1` in MVP (advanced override later), “Open at Login” for the **app** via `SMAppService` (optional), note that LaunchAgent KeepAlive keeps connector running after Start |
| **Account** | SecureField for API key, Save/Update, Clear, “Get API key” link to console.x.ai |
| **Models** | Default model string; simple alias list (name → target), save to config.toml |
| **Advanced** | Upstream URL, request/connect timeouts, max retries, log level; buttons: Reveal config in Finder, Reveal logs, Reinstall LaunchAgent |
| **About** | App version, connector version if detectable, links to repo and docs |

Settings open with activation policy **regular**; closing last settings window returns to **accessory**.

## 7. Configuration & secrets

### 7.1 Paths (aligned with Python connector)

| Path | Purpose |
|------|---------|
| `~/.config/supergrok-zed/config.toml` | Non-secret settings |
| `~/.config/supergrok-zed/env` | `XAI_API_KEY=…` mode `0600` for LaunchAgent bash source |
| `~/Library/Logs/supergrok-zed/` | LaunchAgent stdout/stderr |
| `~/Library/LaunchAgents/com.supergrok.zed.connector.plist` | Agent definition |

### 7.2 Keychain

- Service: `com.andypduk.supergrok-zed`
- Account: `xai-api-key`
- On Start / Save key: write Keychain **and** refresh `env` file for the agent (CLI compatibility)
- Never log key values; never store key in `config.toml` or UserDefaults

### 7.3 Config fields (UI ↔ toml)

Mirror connector defaults:

- `host` (MVP UI may lock to `127.0.0.1`)
- `port`
- `default_model`
- `upstream`
- `request_timeout_s`, `connect_timeout_s`, `max_retries`
- `log_level`, `log_prompts`
- `[aliases]` map

Env overrides remain the connector’s concern when launched; the app should write the file and agent env such that values are stable without requiring shell profile pollution.

## 8. Start / stop / health behavior

### 8.1 Start

1. Require non-empty API key in Keychain (else error UI).
2. Ensure config directory + default `config.toml` exist (create from defaults if missing).
3. Write `env` from Keychain (`chmod 600`).
4. Write LaunchAgent plist with absolute path to bundled connector, `RunAtLoad` + `KeepAlive`, log paths.
5. `launchctl bootout` if already loaded (idempotent), then `bootstrap`.
6. Poll `/healthz` until 200 or timeout (~15–30s); set status Connected or Error with message.

### 8.2 Stop

1. `launchctl bootout` the agent.
2. Confirm health fails / connection refused.
3. Status Stopped.

### 8.3 Health polling

- Interval: **2s** while popover is open; **10s** while backgrounded.
- Success criterion for “on” icon: **HTTP 200** from `GET http://{host}:{port}/healthz`.
- No API key required for health (matches connector).

### 8.4 App quit vs service

- Quitting the menu bar app **does not** stop the LaunchAgent.
- Relaunching the app must detect existing healthy service and show **Connected**.

## 9. Apple design & graphics requirements

- Menu bar images: **template** only (`isTemplate = true` or SF Symbols).
- No multicolored non-template tray icons.
- System typography and semantic colors (`.primary`, `.secondary`, status green/orange/red sparingly).
- Respect Reduce Motion for non-essential animation.
- VoiceOver labels on primary controls and status.
- Prefer standard controls: `Toggle`, `Button`, `SecureField`, `Form` sections.
- Minimum window sizes comfortable for Settings (~620×460 min).

## 10. Security (MVP)

- Default bind remains localhost via config.
- Refuse teaching users to bind `0.0.0.0` without an advanced explicit opt-in (parity with connector `SUPERGROK_ZED_ALLOW_REMOTE`).
- App Sandbox: **off for MVP** (LaunchAgent + writing LaunchAgents + arbitrary bundle paths are painful under sandbox). Target **Developer ID** notarization later if distributing outside the Mac App Store.
- Keychain for secrets; env file 0600 for agent interop.

## 11. Project layout

```
supergrok-zed/
  src/supergrok_zed/                 # existing Python package
  SuperGrokZedApp/
    SuperGrokZedApp.xcodeproj
    SuperGrokZedApp/
      SuperGrokZedApp.swift
      ServiceStore.swift
      ServiceController.swift
      HealthClient.swift
      KeychainStore.swift
      ConfigStore.swift
      AppActivationPolicy.swift
      PopoverView.swift
      Settings/
        SettingsWindowController.swift
        SettingsView.swift
        GeneralSettingsPane.swift
        AccountSettingsPane.swift
        ModelsSettingsPane.swift
        AdvancedSettingsPane.swift
        AboutSettingsPane.swift
      Assets.xcassets
      Info.plist
    Resources/connector/             # generated by bundle script (gitignored large bits; script regenerates)
  scripts/
    bundle-connector.sh
  docs/superpowers/specs/
    2026-07-20-macos-menubar-app-design.md
  tests/                             # Python (existing)
  SuperGrokZedAppTests/              # Swift tests (optional MVP, preferred for Config/Keychain)
```

Large binary trees under `Resources/connector/` should be **gitignored** and produced at build time; CI/docs document the script.

## 12. Tech stack

| Item | Choice |
|------|--------|
| UI | SwiftUI + AppKit where required (settings window, activation policy) |
| Min macOS | **14.0** (Sonoma) |
| Xcode | Scheme `SuperGrokZedApp`; build via Xcode / `xcodebuild` |
| HTTP | `URLSession` for health |
| Python connector | Unchanged public behavior; app is a controller |

## 13. Testing & success criteria

### 13.1 Automated

- Existing Python `pytest` suite remains green.
- Swift unit tests (preferred): ConfigStore round-trip, Keychain mock or integration, ServiceController plist path generation (no launchctl required).

### 13.2 Manual success criteria

1. Fresh machine path: install app → enter API key → Start → `/healthz` 200 and icon “on”.
2. Stop → icon “off”, port not listening.
3. Change port in Settings → Stop/Start → health uses new port; Copy base URL reflects port.
4. Open xAI Console and GitHub from UI.
5. Quit app while service running → connector keeps running; reopen app shows Connected.
6. Zed can use `http://127.0.0.1:{port}/v1` with model alias `supergrok` (documented + Copy snippet).

## 14. Implementation order

1. Xcode app skeleton: `LSUIElement`, MenuBarExtra popover, template icon states (mock status).
2. KeychainStore + Account settings; ConfigStore + remaining settings panes.
3. HealthClient + ServiceStore status machine + icon binding.
4. `bundle-connector.sh` + ServiceController LaunchAgent start/stop.
5. Polish copy, About, README “Mac app” section, smoke checklist.

## 15. Zed documentation (in-app + README)

Provide a copyable settings snippet:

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

Note: native `x_ai` provider can coexist; connector is optional for aliases/logging/local control. Dummy client API key (`local`) if Zed UI requires one.

## 16. Decisions log

| Topic | Choice | Rationale |
|-------|--------|-----------|
| Bundle Python | Yes | Zero CLI setup for users |
| LaunchAgent | Yes | Service survives app quit |
| Popover | Yes | Clear status + Start/Stop |
| Same repo | Yes | Version app with connector |
| Keychain + env file | Yes | Security + existing agent interop |
| No full sandbox MVP | Yes | LaunchAgent control pragmatism |
