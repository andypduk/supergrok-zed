# SuperGrok for Zed — macOS Menu Bar App Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship a native macOS menu-bar app (LSUIElement) that stores the xAI API key in Keychain, edits connector config, starts/stops a LaunchAgent running a **bundled** Python `supergrok-zed` server, and shows an “on” icon when `GET /healthz` succeeds.

**Architecture:** SwiftUI `MenuBarExtra` popover + AppKit settings window. `@Observable` `ServiceStore` owns status. `ServiceController` writes LaunchAgent plist + env file and shells `launchctl`. `HealthClient` polls localhost. Python connector remains the proxy; the app only controls it.

**Tech Stack:** Swift 5.9+, SwiftUI, AppKit, Security (Keychain), ServiceManagement (optional Open at Login), URLSession, Xcode 16+/26, macOS 14+, existing Python package + `scripts/bundle-connector.sh` (uv + venv or python-build-standalone).

**Spec:** `docs/superpowers/specs/2026-07-20-macos-menubar-app-design.md`

## Global Constraints

- Display name: **SuperGrok for Zed**; Bundle ID: **`com.andypduk.supergrok-zed`**
- LaunchAgent label: **`com.supergrok.zed.connector`** (same as Python CLI)
- Min macOS: **14.0**; menu-bar only (`LSUIElement` / activation policy `.accessory`)
- Menu bar icons: **template only** (SF Symbols OK)
- API key: **Keychain only** (never config.toml / UserDefaults); also write `~/.config/supergrok-zed/env` mode **0600** for the agent
- Config path: **`~/.config/supergrok-zed/config.toml`**
- Health “on” = HTTP **200** from `GET http://{host}:{port}/healthz`
- Quitting the app **must not** stop the LaunchAgent
- App Sandbox: **off** for MVP
- Same repo: all app code under **`SuperGrokZedApp/`**
- Do not rewrite the Python proxy in Swift

## File map

| Path | Responsibility |
|------|----------------|
| `SuperGrokZedApp/project.yml` | XcodeGen project definition |
| `SuperGrokZedApp/SuperGrokZedApp/Info.plist` | LSUIElement, bundle metadata |
| `SuperGrokZedApp/SuperGrokZedApp/SuperGrokZedApp.swift` | `@main` MenuBarExtra |
| `SuperGrokZedApp/SuperGrokZedApp/AppActivationPolicy.swift` | accessory ↔ regular |
| `SuperGrokZedApp/SuperGrokZedApp/ServiceStatus.swift` | Status enum |
| `SuperGrokZedApp/SuperGrokZedApp/KeychainStore.swift` | API key CRUD |
| `SuperGrokZedApp/SuperGrokZedApp/ConnectorConfig.swift` | Config model + defaults |
| `SuperGrokZedApp/SuperGrokZedApp/ConfigStore.swift` | TOML read/write |
| `SuperGrokZedApp/SuperGrokZedApp/HealthClient.swift` | `/healthz` probe |
| `SuperGrokZedApp/SuperGrokZedApp/ServiceController.swift` | LaunchAgent + paths |
| `SuperGrokZedApp/SuperGrokZedApp/ServiceStore.swift` | Observable orchestration |
| `SuperGrokZedApp/SuperGrokZedApp/PopoverView.swift` | Menu bar popover UI |
| `SuperGrokZedApp/SuperGrokZedApp/Settings/*` | Settings window + panes |
| `SuperGrokZedApp/SuperGrokZedAppTests/*` | Unit tests |
| `scripts/bundle-connector.sh` | Bundle Python into Resources/connector |
| `.gitignore` | Ignore `Resources/connector/` build products |
| `README.md` | Mac app section |

---

### Task 1: Xcode project skeleton + MenuBarExtra shell

**Files:**
- Create: `SuperGrokZedApp/project.yml`
- Create: `SuperGrokZedApp/SuperGrokZedApp/Info.plist`
- Create: `SuperGrokZedApp/SuperGrokZedApp/SuperGrokZedApp.swift`
- Create: `SuperGrokZedApp/SuperGrokZedApp/AppActivationPolicy.swift`
- Create: `SuperGrokZedApp/SuperGrokZedApp/ServiceStatus.swift`
- Create: `SuperGrokZedApp/SuperGrokZedApp/PopoverView.swift` (minimal placeholder)
- Create: `SuperGrokZedApp/SuperGrokZedApp/ServiceStore.swift` (stub status only)
- Modify: `.gitignore`
- Modify: `README.md` (one-line pointer until Task 9)

**Interfaces:**
- Produces: `ServiceStatus` enum; stub `@Observable final class ServiceStore` with `var status: ServiceStatus`; `AppActivationPolicy.enter()/leave()`; buildable scheme `SuperGrokZedApp`

- [ ] **Step 1: Ensure tools**

```bash
cd /Users/andy/Development/supergrok-zed
which xcodegen || brew install xcodegen
xcodebuild -version
```

Expected: Xcode present; xcodegen available after install if needed.

- [ ] **Step 2: Write `project.yml`**

```yaml
name: SuperGrokZedApp
options:
  bundleIdPrefix: com.andypduk
  deploymentTarget:
    macOS: "14.0"
  createIntermediateGroups: true
settings:
  base:
    SWIFT_VERSION: "5.9"
    MACOSX_DEPLOYMENT_TARGET: "14.0"
    CODE_SIGN_STYLE: Automatic
    DEVELOPMENT_TEAM: "" # set locally if signing
targets:
  SuperGrokZedApp:
    type: application
    platform: macOS
    sources:
      - SuperGrokZedApp
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.andypduk.supergrok-zed
        PRODUCT_NAME: SuperGrok for Zed
        INFOPLIST_FILE: SuperGrokZedApp/Info.plist
        GENERATE_INFOPLIST_FILE: false
        COMBINE_HIDPI_IMAGES: true
        LD_RUNPATH_SEARCH_PATHS: "@executable_path/../Frameworks"
        ENABLE_HARDENED_RUNTIME: true
        # Sandbox off for MVP
        ENABLE_APP_SANDBOX: false
    scheme:
      testTargets:
        - SuperGrokZedAppTests
  SuperGrokZedAppTests:
    type: bundle.unit-test
    platform: macOS
    sources:
      - SuperGrokZedAppTests
    dependencies:
      - target: SuperGrokZedApp
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.andypduk.supergrok-zed.tests
        GENERATE_INFOPLIST_FILE: true
```

- [ ] **Step 3: Write Info.plist**

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>$(EXECUTABLE_NAME)</string>
	<key>CFBundleIdentifier</key>
	<string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>$(PRODUCT_NAME)</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>0.1.0</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>LSUIElement</key>
	<true/>
	<key>NSHumanReadableCopyright</key>
	<string>Copyright © SuperGrok for Zed</string>
	<key>NSPrincipalClass</key>
	<string>NSApplication</string>
</dict>
</plist>
```

- [ ] **Step 4: Write shell Swift sources**

`ServiceStatus.swift`:

```swift
import Foundation

enum ServiceStatus: Equatable, Sendable {
    case stopped
    case starting
    case connected
    case error(String)

    var title: String {
        switch self {
        case .stopped: "Stopped"
        case .starting: "Starting…"
        case .connected: "Connected"
        case .error: "Error"
        }
    }

    var systemImage: String {
        switch self {
        case .stopped: "bolt.horizontal.circle"
        case .starting: "bolt.horizontal.circle"
        case .connected: "bolt.horizontal.circle.fill"
        case .error: "exclamationmark.triangle"
        }
    }

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}
```

`AppActivationPolicy.swift`:

```swift
import AppKit

@MainActor
enum AppActivationPolicy {
    private static var count = 0

    static func enter() {
        count += 1
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func leave() {
        count = max(0, count - 1)
        guard count == 0 else { return }
        Task { @MainActor in
            NSApp.setActivationPolicy(.accessory)
        }
    }
}
```

`ServiceStore.swift` (stub):

```swift
import Foundation
import Observation

@MainActor
@Observable
final class ServiceStore {
    var status: ServiceStatus = .stopped
    var lastError: String?
    var baseURLString: String = "http://127.0.0.1:8787/v1"
    var hasAPIKey: Bool = false

    func start() async {
        status = .starting
        // Wired in later tasks
        status = .error("Service not wired yet")
    }

    func stop() async {
        status = .stopped
    }

    func refreshHealth() async {}
}
```

`PopoverView.swift` (minimal):

```swift
import SwiftUI

struct PopoverView: View {
    @Bindable var store: ServiceStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("SuperGrok for Zed")
                    .font(.headline)
                Spacer()
                Text(store.status.title)
                    .font(.subheadline)
                    .foregroundStyle(store.status.isConnected ? .green : .secondary)
            }
            Text("Connector controls will appear here.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Divider()
            Button("Quit SuperGrok for Zed") {
                NSApplication.shared.terminate(nil)
            }
        }
        .padding(16)
        .frame(width: 320)
    }
}

import AppKit
```

`SuperGrokZedApp.swift`:

```swift
import SwiftUI

@main
struct SuperGrokZedApp: App {
    @State private var store = ServiceStore()

    var body: some Scene {
        MenuBarExtra {
            PopoverView(store: store)
        } label: {
            Image(systemName: store.status.systemImage)
                .symbolRenderingMode(.monochrome)
                .accessibilityLabel("SuperGrok for Zed — \(store.status.title)")
        }
        .menuBarExtraStyle(.window)
    }
}
```

- [ ] **Step 5: gitignore connector build tree**

Add to root `.gitignore`:

```
SuperGrokZedApp/SuperGrokZedApp/Resources/connector/
SuperGrokZedApp/*.xcodeproj/xcuserdata/
SuperGrokZedApp/*.xcworkspace/xcuserdata/
```

- [ ] **Step 6: Generate + build**

```bash
cd /Users/andy/Development/supergrok-zed/SuperGrokZedApp
mkdir -p SuperGrokZedAppTests
# empty tests placeholder
cat > SuperGrokZedAppTests/PlaceholderTests.swift <<'EOF'
import XCTest
final class PlaceholderTests: XCTestCase {
    func testTrue() { XCTAssertTrue(true) }
}
EOF
xcodegen generate
xcodebuild -scheme SuperGrokZedApp -configuration Debug -destination 'platform=macOS' build
```

Expected: **BUILD SUCCEEDED**

- [ ] **Step 7: Commit**

```bash
cd /Users/andy/Development/supergrok-zed
git add SuperGrokZedApp .gitignore
git commit -m "feat(app): scaffold SuperGrok for Zed menu bar shell"
```

---

### Task 2: KeychainStore

**Files:**
- Create: `SuperGrokZedApp/SuperGrokZedApp/KeychainStore.swift`
- Create: `SuperGrokZedApp/SuperGrokZedAppTests/KeychainStoreTests.swift`

**Interfaces:**
- Produces:
  ```swift
  enum KeychainStore {
      static let service = "com.andypduk.supergrok-zed"
      static let account = "xai-api-key"
      static func saveAPIKey(_ key: String) throws
      static func loadAPIKey() throws -> String?
      static func deleteAPIKey() throws
  }
  ```

- [ ] **Step 1: Write failing tests**

```swift
import XCTest
@testable import SuperGrok_for_Zed // adjust module name to PRODUCT_MODULE_NAME from build

final class KeychainStoreTests: XCTestCase {
    override func setUp() {
        super.setUp()
        try? KeychainStore.deleteAPIKey()
    }

    override func tearDown() {
        try? KeychainStore.deleteAPIKey()
        super.tearDown()
    }

    func testSaveLoadDelete() throws {
        XCTAssertNil(try KeychainStore.loadAPIKey())
        try KeychainStore.saveAPIKey("test-key-123")
        XCTAssertEqual(try KeychainStore.loadAPIKey(), "test-key-123")
        try KeychainStore.deleteAPIKey()
        XCTAssertNil(try KeychainStore.loadAPIKey())
    }

    func testOverwrite() throws {
        try KeychainStore.saveAPIKey("a")
        try KeychainStore.saveAPIKey("b")
        XCTAssertEqual(try KeychainStore.loadAPIKey(), "b")
    }
}
```

Note: XcodeGen PRODUCT_NAME has spaces → module may be `SuperGrok_for_Zed`. After generate, check `PRODUCT_MODULE_NAME` and fix `@testable import`. Prefer setting in project.yml:

```yaml
PRODUCT_MODULE_NAME: SuperGrokZedApp
```

Add that to app target settings.

- [ ] **Step 2: Run tests — expect FAIL**

```bash
cd SuperGrokZedApp && xcodegen generate
xcodebuild test -scheme SuperGrokZedApp -destination 'platform=macOS' -only-testing:SuperGrokZedAppTests/KeychainStoreTests
```

- [ ] **Step 3: Implement KeychainStore**

```swift
import Foundation
import Security

enum KeychainStore {
    static let service = "com.andypduk.supergrok-zed"
    static let account = "xai-api-key"

    static func saveAPIKey(_ key: String) throws {
        let data = Data(key.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.unhandled(status)
        }
    }

    static func loadAPIKey() throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else {
            throw KeychainError.unhandled(status)
        }
        return String(data: data, encoding: .utf8)
    }

    static func deleteAPIKey() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unhandled(status)
        }
    }

    enum KeychainError: Error {
        case unhandled(OSStatus)
    }
}
```

- [ ] **Step 4: Run tests — expect PASS**

- [ ] **Step 5: Commit**

```bash
git add SuperGrokZedApp
git commit -m "feat(app): Keychain API key storage"
```

---

### Task 3: ConnectorConfig + ConfigStore

**Files:**
- Create: `SuperGrokZedApp/SuperGrokZedApp/ConnectorConfig.swift`
- Create: `SuperGrokZedApp/SuperGrokZedApp/ConfigStore.swift`
- Create: `SuperGrokZedApp/SuperGrokZedAppTests/ConfigStoreTests.swift`

**Interfaces:**
- Produces:
  ```swift
  struct ConnectorConfig: Equatable, Sendable {
      var host: String
      var port: Int
      var defaultModel: String
      var upstream: String
      var requestTimeoutS: Double
      var connectTimeoutS: Double
      var maxRetries: Int
      var logLevel: String
      var logPrompts: Bool
      var aliases: [String: String]
      static let `default`: ConnectorConfig
      var healthURL: URL { ... }
      var openAIBaseURLString: String { "http://\(host):\(port)/v1" }
  }
  struct ConfigStore {
      var configDirectory: URL
      var configFileURL: URL
      var envFileURL: URL
      func load() throws -> ConnectorConfig
      func save(_ config: ConnectorConfig) throws
      func writeEnvFile(apiKey: String) throws
      func ensureDefaultsIfMissing() throws
  }
  ```

- [ ] **Step 1: Write failing ConfigStore tests** using a temp directory injected via `ConfigStore(home: tempURL)` initializer.

```swift
func testRoundTrip() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = ConfigStore(configDirectory: dir)
    var cfg = ConnectorConfig.default
    cfg.port = 9999
    cfg.aliases["fast"] = "grok-fast"
    try store.save(cfg)
    let loaded = try store.load()
    XCTAssertEqual(loaded.port, 9999)
    XCTAssertEqual(loaded.aliases["fast"], "grok-fast")
}

func testWriteEnvPermissions() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = ConfigStore(configDirectory: dir)
    try store.writeEnvFile(apiKey: "secret")
    let text = try String(contentsOf: store.envFileURL, encoding: .utf8)
    XCTAssertTrue(text.contains("XAI_API_KEY=secret"))
    let attrs = try FileManager.default.attributesOfItem(atPath: store.envFileURL.path)
    let mode = attrs[.posixPermissions] as? NSNumber
    XCTAssertEqual(mode?.intValue ?? 0, 0o600)
}
```

- [ ] **Step 2: Implement ConnectorConfig + ConfigStore**

Use a **minimal TOML writer/reader** for known keys only (no full TOML library required for MVP):

- On **save**: write a deterministic multi-line string matching the Python `DEFAULT_CONFIG_TOML` shape.
- On **load**: if file missing, return `.default`. If present, parse with simple line/regex rules for keys and `[aliases]` section.

Defaults must match Python:

```
host=127.0.0.1 port=8787 default_model=grok-4.5
upstream=https://api.x.ai/v1
request_timeout_s=600 connect_timeout_s=10 max_retries=2
log_level=info log_prompts=false
aliases: supergrok→grok-4.5, grok→grok-4.5
```

`writeEnvFile`:

```swift
func writeEnvFile(apiKey: String) throws {
    try FileManager.default.createDirectory(at: configDirectory, withIntermediateDirectories: true)
    let body = "XAI_API_KEY=\(apiKey)\n"
    try body.write(to: envFileURL, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: envFileURL.path)
}
```

Default paths when using home:

```swift
init(configDirectory: URL? = nil) {
    if let configDirectory {
        self.configDirectory = configDirectory
    } else {
        self.configDirectory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/supergrok-zed")
    }
    self.configFileURL = self.configDirectory.appendingPathComponent("config.toml")
    self.envFileURL = self.configDirectory.appendingPathComponent("env")
}
```

- [ ] **Step 3: Tests PASS**

- [ ] **Step 4: Commit**

```bash
git commit -am "feat(app): config.toml and env file store"
```

---

### Task 4: HealthClient + ServiceStore status machine

**Files:**
- Create: `SuperGrokZedApp/SuperGrokZedApp/HealthClient.swift`
- Modify: `ServiceStore.swift`
- Create: `SuperGrokZedApp/SuperGrokZedAppTests/HealthClientTests.swift` (URLProtocol mock)

**Interfaces:**
- Produces:
  ```swift
  struct HealthClient: Sendable {
      var session: URLSession
      func check(url: URL) async -> Bool
  }
  // ServiceStore
  func startPolling()
  func stopPolling()
  func refreshHealth() async
  var config: ConnectorConfig
  ```

- [ ] **Step 1: HealthClient implementation**

```swift
import Foundation

struct HealthClient: Sendable {
    var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 2
        c.timeoutIntervalForResource = 2
        return URLSession(configuration: c)
    }()

    func check(url: URL) async -> Bool {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        do {
            let (_, response) = try await session.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }
}
```

- [ ] **Step 2: URLProtocol mock test** that registers a stub returning 200 for health and asserts `check` is true; 500 → false.

- [ ] **Step 3: Wire ServiceStore**

```swift
@MainActor
@Observable
final class ServiceStore {
    var status: ServiceStatus = .stopped
    var lastError: String?
    var config: ConnectorConfig = .default
    var hasAPIKey: Bool = false

    private let health = HealthClient()
    private let configStore = ConfigStore()
    private var pollTask: Task<Void, Never>?

    var baseURLString: String { config.openAIBaseURLString }

    init() {
        reloadFromDisk()
    }

    func reloadFromDisk() {
        config = (try? configStore.load()) ?? .default
        hasAPIKey = ((try? KeychainStore.loadAPIKey())?.isEmpty == false)
    }

    func startPolling(intervalNanoseconds: UInt64 = 10_000_000_000) {
        stopPolling()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshHealth()
                try? await Task.sleep(nanoseconds: intervalNanoseconds)
            }
        }
    }

    func setPopoverPolling(_ open: Bool) {
        startPolling(intervalNanoseconds: open ? 2_000_000_000 : 10_000_000_000)
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    func refreshHealth() async {
        if case .starting = status { return }
        let ok = await health.check(url: config.healthURL)
        if ok {
            status = .connected
            lastError = nil
        } else if case .connected = status {
            status = .stopped
        }
        // leave .error and .stopped alone when not connected
    }

    // start/stop filled in Task 6
}
```

`ConnectorConfig.healthURL`:

```swift
var healthURL: URL {
    URL(string: "http://\(host):\(port)/healthz")!
}
```

- [ ] **Step 4: Call `store.startPolling()` from `SuperGrokZedApp.init` / `.onAppear` of PopoverView; use 2s when popover appears.**

- [ ] **Step 5: Build + test + commit**

```bash
git commit -am "feat(app): health polling and connection status"
```

---

### Task 5: Settings window + panes

**Files:**
- Create: `SuperGrokZedApp/SuperGrokZedApp/Settings/SettingsTab.swift`
- Create: `SuperGrokZedApp/SuperGrokZedApp/Settings/SettingsNavigation.swift`
- Create: `SuperGrokZedApp/SuperGrokZedApp/Settings/SettingsWindowController.swift` (adapt skill reference + `AppActivationPolicy.enter/leave` on show/close)
- Create: `SuperGrokZedApp/SuperGrokZedApp/Settings/SettingsView.swift`
- Create: `GeneralSettingsPane.swift`, `AccountSettingsPane.swift`, `ModelsSettingsPane.swift`, `AdvancedSettingsPane.swift`, `AboutSettingsPane.swift`

**Interfaces:**
- Produces: `SettingsWindowController.show(tab:)`
- Account pane: SecureField → `KeychainStore.saveAPIKey` + `configStore.writeEnvFile`
- General: port binding to `ConnectorConfig` via store
- Models: default model + aliases dictionary editor (simple: two TextFields + Add for MVP, or list of pairs)
- Advanced: upstream, timeouts, retries, log level; Reveal in Finder for config + logs
- About: version from Bundle; links

- [ ] **Step 1: Copy/adapt SettingsWindowController from**  
  `/Users/andy/.agents/skills/macos-settings-ui/references/SettingsWindowController.swift`  
  and SettingsView pattern from references. Use:

```swift
enum SettingsTab: String, CaseIterable, Identifiable {
    case general, account, models, advanced, about
    var id: Self { self }
    var title: String { ... }
    var systemImage: String { ... } // gearshape, key, cpu, slider.horizontal.3, info.circle
}
```

- [ ] **Step 2: Implement panes with grouped Form**

Every pane:

```swift
.formStyle(.grouped)
.scrollContentBackground(.hidden)
.contentMargins(.top, 8, for: .scrollContent)
```

Account pane essentials:

```swift
@State private var apiKey: String = ""
@State private var message: String?

// onAppear: apiKey = (try? KeychainStore.loadAPIKey()) ?? ""
// Save button:
try KeychainStore.saveAPIKey(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))
try ConfigStore().writeEnvFile(apiKey: trimmed)
store.hasAPIKey = !trimmed.isEmpty
// Link: NSWorkspace.shared.open(URL(string: "https://console.x.ai")!)
```

General: `TextField` for port (Int), save via `ConfigStore.save`.

Models: default model TextField; ForEach alias keys with remove; add row.

Advanced: reveal:

```swift
NSWorkspace.shared.activateFileViewerSelecting([configStore.configFileURL])
// logs:
let logs = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/supergrok-zed")
```

About: `Bundle.main.infoDictionary?["CFBundleShortVersionString"]`

- [ ] **Step 3: Pass `ServiceStore` into settings** via environment or `SettingsWindowController.show(store:)`

Simplest MVP: `ServiceStore` is a shared singleton:

```swift
@MainActor
enum AppServices {
    static let store = ServiceStore()
}
```

Update `@main` to use `AppServices.store` so Settings and Popover share state.

- [ ] **Step 4: Build and manually open Settings from Popover button**

- [ ] **Step 5: Commit**

```bash
git commit -am "feat(app): native settings for key and config"
```

---

### Task 6: ServiceController (LaunchAgent start/stop)

**Files:**
- Create: `SuperGrokZedApp/SuperGrokZedApp/ServiceController.swift`
- Create: `SuperGrokZedApp/SuperGrokZedAppTests/ServiceControllerTests.swift` (plist generation only)
- Modify: `ServiceStore.swift` start/stop

**Interfaces:**
- Produces:
  ```swift
  struct ServiceController: Sendable {
      static let agentLabel = "com.supergrok.zed.connector"
      func bundledPythonURL() throws -> URL
      func bundledServeCommand() throws -> (executable: URL, arguments: [String])
      func launchAgentPlistURL() -> URL
      func logsDirectory() -> URL
      func renderPlist(executable: URL, arguments: [String], envFile: URL, logsDir: URL) -> String
      func installAndStart(config: ConnectorConfig, apiKey: String) async throws
      func stop() async throws
      func isAgentLoaded() -> Bool
  }
  ```

- [ ] **Step 1: Resolve bundle paths**

```swift
func connectorRoot() throws -> URL {
    guard let res = Bundle.main.resourceURL?
        .appendingPathComponent("connector", isDirectory: true)
    else { throw ServiceError.missingBundle }
    return res
}

// Prefer bin/supergrok-zed; fallback: bin/python -m supergrok_zed
func bundledServeCommand() throws -> (URL, [String]) {
    let root = try connectorRoot()
    let script = root.appendingPathComponent("bin/supergrok-zed")
    if FileManager.default.isExecutableFile(atPath: script.path) {
        return (script, ["serve"])
    }
    let python = root.appendingPathComponent("bin/python3")
    guard FileManager.default.isExecutableFile(atPath: python.path) else {
        throw ServiceError.missingBundle
    }
    return (python, ["-m", "supergrok_zed", "serve"])
}
```

- [ ] **Step 2: Plist template** (bash source env, KeepAlive, RunAtLoad)

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.supergrok.zed.connector</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>-lc</string>
    <string>set -a; source "ENV_PATH"; set +a; export SUPERGROK_ZED_HOST="HOST"; export SUPERGROK_ZED_PORT="PORT"; exec "EXEC" ARGS</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>StandardOutPath</key>
  <string>LOGS/stdout.log</string>
  <key>StandardErrorPath</key>
  <string>LOGS/stderr.log</string>
</dict>
</plist>
```

Build the `-lc` string carefully with escaped quotes. Unit-test that `renderPlist` contains the agent label, env path, and executable path.

- [ ] **Step 3: launchctl helpers**

```swift
func runLaunchctl(_ args: [String]) throws {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
    p.arguments = args
    let err = Pipe()
    p.standardError = err
    try p.run()
    p.waitUntilExit()
    // bootout may fail if not loaded — allow non-zero for bootout only
}

// uid domain:
let domain = "gui/\(getuid())"
// stop: launchctl bootout domain/label
// start: write plist → launchctl bootstrap domain plistPath
```

`installAndStart`:

1. `ConfigStore().ensureDefaultsIfMissing()` / save current config  
2. `writeEnvFile(apiKey:)`  
3. Resolve command  
4. Write plist to `~/Library/LaunchAgents/com.supergrok.zed.connector.plist`  
5. `bootout` ignore failure  
6. `bootstrap gui/$UID plist`  
7. Return; caller polls health  

- [ ] **Step 4: ServiceStore.start/stop**

```swift
func start() async {
    reloadFromDisk()
    guard let key = try? KeychainStore.loadAPIKey(), !key.isEmpty else {
        status = .error("Add an API key in Settings")
        return
    }
    status = .starting
    lastError = nil
    do {
        try await ServiceController().installAndStart(config: config, apiKey: key)
        // poll up to 30s
        for _ in 0..<30 {
            if await health.check(url: config.healthURL) {
                status = .connected
                return
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        status = .error("Timed out waiting for health check")
    } catch {
        status = .error(error.localizedDescription)
    }
}

func stop() async {
    do {
        try await ServiceController().stop()
        status = .stopped
    } catch {
        status = .error(error.localizedDescription)
    }
}
```

- [ ] **Step 5: Unit tests for plist rendering only**

- [ ] **Step 6: Commit**

```bash
git commit -am "feat(app): LaunchAgent start and stop controller"
```

---

### Task 7: Popover UI complete (HIG)

**Files:**
- Modify: `PopoverView.swift`
- Modify: `SuperGrokZedApp.swift` if needed

**Interfaces:** Consumes full `ServiceStore`

- [ ] **Step 1: Implement popover layout**

```swift
struct PopoverView: View {
    @Bindable var store: ServiceStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if !store.hasAPIKey {
                Text("Add an API key in Settings before starting.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button(store.status.isConnected || store.status == .starting ? "Stop" : "Start") {
                    Task {
                        if store.status.isConnected || store.status == .starting {
                            await store.stop()
                        } else {
                            await store.start()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!store.hasAPIKey && !store.status.isConnected)
                .keyboardShortcut(.defaultAction)

                if store.status == .starting {
                    ProgressView().controlSize(.small)
                }
            }
            if case .error(let msg) = store.status {
                Text(msg).font(.caption).foregroundStyle(.red)
            }
            Divider()
            Button("Settings…") { SettingsWindowController.show(tab: .account) }
            Button("Open xAI Console") {
                NSWorkspace.shared.open(URL(string: "https://console.x.ai")!)
            }
            Button("Open GitHub") {
                NSWorkspace.shared.open(URL(string: "https://github.com/andypduk/supergrok-zed")!)
            }
            Button("Copy base URL") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(store.baseURLString, forType: .string)
            }
            Button("Copy Zed settings snippet") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(store.zedSnippet, forType: .string)
            }
            Divider()
            Text(store.baseURLString)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Button("Quit SuperGrok for Zed") {
                NSApp.terminate(nil)
            }
        }
        .padding(16)
        .frame(width: 320)
        .onAppear {
            store.reloadFromDisk()
            store.setPopoverPolling(true)
            Task { await store.refreshHealth() }
        }
        .onDisappear {
            store.setPopoverPolling(false)
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("SuperGrok for Zed").font(.headline)
                Text(store.status.title)
                    .font(.subheadline)
                    .foregroundStyle(statusColor)
            }
            Spacer()
            Image(systemName: store.status.systemImage)
                .imageScale(.large)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(statusColor)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("SuperGrok for Zed, \(store.status.title)")
    }

    private var statusColor: Color {
        switch store.status {
        case .connected: .green
        case .error: .orange
        case .starting: .secondary
        case .stopped: .secondary
        }
    }
}
```

Add `ServiceStore.zedSnippet` computed property generating JSON from current port.

- [ ] **Step 2: Build + run app; verify popover layout**

```bash
xcodebuild -scheme SuperGrokZedApp -configuration Debug -destination 'platform=macOS' build
# open derived data app or: xcodebuild ... -derivedDataPath /tmp/sgz && open ...
```

- [ ] **Step 3: Commit**

```bash
git commit -am "feat(app): complete menu bar popover UX"
```

---

### Task 8: bundle-connector.sh + Xcode copy resources

**Files:**
- Create: `scripts/bundle-connector.sh`
- Modify: `project.yml` (copy Resources; optional Run Script phase)
- Create: `SuperGrokZedApp/SuperGrokZedApp/Resources/.gitkeep` (connector ignored)

**Interfaces:** Produces `SuperGrokZedApp/SuperGrokZedApp/Resources/connector/` with `bin/python3` and installed `supergrok_zed` package.

- [ ] **Step 1: Write `scripts/bundle-connector.sh`**

```bash
#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${ROOT}/SuperGrokZedApp/SuperGrokZedApp/Resources/connector"
mkdir -p "$OUT"

# Strategy: create a venv in OUT using system/uv python, install local package editable or wheel.
if ! command -v uv >/dev/null; then
  echo "uv is required (https://github.com/astral-sh/uv)" >&2
  exit 1
fi

rm -rf "$OUT"
uv venv "$OUT" --python 3.12 || uv venv "$OUT"
# shellcheck disable=SC1091
source "$OUT/bin/activate"
uv pip install "$ROOT"
# Ensure entrypoint exists
test -x "$OUT/bin/supergrok-zed" || test -x "$OUT/bin/python3"
echo "Bundled connector at $OUT"
"$OUT/bin/python" -c "import supergrok_zed; print(supergrok_zed.__version__)"
```

Make executable: `chmod +x scripts/bundle-connector.sh`

- [ ] **Step 2: Add XcodeGen pre-build script phase** (or document manual run before build):

```yaml
    preBuildScripts:
      - name: Bundle Python Connector
        script: |
          set -e
          "${SRCROOT}/../scripts/bundle-connector.sh"
        basedOnDependencyAnalysis: false
```

If `SRCROOT` is `SuperGrokZedApp`, path `../scripts/bundle-connector.sh` is correct.

- [ ] **Step 3: Ensure Resources are in the target**

```yaml
    sources:
      - path: SuperGrokZedApp
        excludes:
          - "**/*.md"
    resources:
      - path: SuperGrokZedApp/Resources
        optional: true
```

- [ ] **Step 4: Run bundle script + verify**

```bash
./scripts/bundle-connector.sh
# OUT/bin/supergrok-zed serve  # quick smoke with XAI_API_KEY if available
```

- [ ] **Step 5: Commit script + project.yml (not the venv tree)**

```bash
git add scripts/bundle-connector.sh SuperGrokZedApp/project.yml SuperGrokZedApp/SuperGrokZedApp/Resources/.gitkeep
git commit -m "build: bundle Python connector into app resources"
```

---

### Task 9: README + end-to-end smoke checklist

**Files:**
- Modify: `README.md`
- Modify: design spec status → Implemented when smoke done
- Optional: `docs/superpowers/specs/2026-07-20-macos-menubar-app-design.md` status line

- [x] **Step 1: README section “Mac menu bar app”**

Include:
1. Prerequisites: Xcode 16+, uv, macOS 14+
2. `./scripts/bundle-connector.sh`
3. `cd SuperGrokZedApp && xcodegen generate && open SuperGrokZedApp.xcodeproj`
4. Run scheme; enter API key; Start; curl health
5. Zed snippet
6. Logs path
7. Note: service keeps running after Quit

- [x] **Step 2: Full automated verification**

```bash
cd /Users/andy/Development/supergrok-zed
source .venv/bin/activate 2>/dev/null || true
pytest -q
cd SuperGrokZedApp && xcodegen generate
xcodebuild test -scheme SuperGrokZedApp -destination 'platform=macOS'
```

Expected: Python tests pass; Swift tests pass.

- [x] **Step 3: Manual smoke (if XAI_API_KEY available)**

1. Run app  
2. Save API key  
3. Start → icon filled / Connected  
4. `curl -s http://127.0.0.1:8787/healthz`  
5. Quit app → curl still works  
6. Relaunch app → Connected  
7. Stop → curl fails  

If no key: document SKIPPED and still verify Stopped UI + Settings + bundle path exists.

- [x] **Step 4: Commit**

```bash
git commit -am "docs: Mac app install and smoke instructions"
```

---

## Plan self-review

**Spec coverage**

| Spec area | Task |
|-----------|------|
| MenuBarExtra popover | 1, 7 |
| Template / SF Symbol icons | 1, 4, 7 |
| Keychain API key | 2, 5 |
| Config + Settings panes | 3, 5 |
| Health → on icon | 4, 7 |
| LaunchAgent start/stop | 6 |
| Bundled connector | 8 |
| Quit keeps service | 6, 9 |
| Links console/GitHub | 7 |
| Copy Zed snippet | 7 |
| README | 9 |
| Sandbox off / LSUIElement | 1 |

**Placeholder scan:** none intentional; module name fixed via `PRODUCT_MODULE_NAME`.

**Type consistency:** `ServiceStatus`, `ConnectorConfig`, `ServiceStore`, `ConfigStore`, `KeychainStore`, `HealthClient`, `ServiceController`, `SettingsWindowController.show`.

---

## Execution handoff

Plan complete and saved to `docs/superpowers/plans/2026-07-20-macos-menubar-app.md`.

**Two execution options:**

1. **Subagent-Driven (recommended)** — fresh subagent per task, review between tasks  
2. **Inline Execution** — implement in this session with checkpoints  

Which approach?
