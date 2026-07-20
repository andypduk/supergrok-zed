import AppKit
import Foundation
import Observation

/// Shared services so Popover and Settings observe the same `ServiceStore`.
@MainActor
enum AppServices {
    static let store = ServiceStore()
}

@MainActor
@Observable
final class ServiceStore {
    var status: ServiceStatus = .stopped
    var lastError: String?
    var config: ConnectorConfig = .default
    var hasAPIKey: Bool = false
    var hasOAuthSession: Bool = false

    private let health: HealthClient
    let configStore: ConfigStore
    private var pollTask: Task<Void, Never>?
    /// Invalidated by `stop()` so in-flight `start()` cannot clobber status.
    private var startGeneration = UUID()

    /// User (or wake recovery) intends the connector to stay up.
    /// Cleared only by explicit Stop — not by a transient health blip after sleep.
    private(set) var wantsRunning = false
    private var consecutiveHealthFailures = 0
    private var isRecovering = false
    // Tokens only; app is a singleton so cleanup is optional.
    nonisolated(unsafe) private var wakeObserver: NSObjectProtocol?
    nonisolated(unsafe) private var screensDidWakeObserver: NSObjectProtocol?

    /// Failed health checks before treating the connector as down / recovering.
    static let healthFailureThreshold = 2

    var baseURLString: String { config.openAIBaseURLString }

    /// Active mode has credentials required to start.
    var hasActiveCredentials: Bool {
        switch config.authMode {
        case .apiKey: return hasAPIKey
        case .oauth: return hasOAuthSession
        }
    }

    var credentialsHint: String {
        switch config.authMode {
        case .apiKey: return "Add an API key in Settings before starting."
        case .oauth: return "Sign in with xAI in Settings before starting."
        }
    }

    /// Copyable Zed `settings.json` keys to merge into the existing root object
    /// (do not paste as a second top-level `{...}` — Zed only reads the first).
    var zedSnippet: String {
        """
        // Merge these keys into your existing Zed settings.json root object.
        // Do not paste as a second JSON object after the closing brace.
        // In Agent settings, set OpenAI API key to any dummy value (e.g. local).
        // Select model "supergrok" (not gpt-*). api_url routes ALL openai provider traffic to the connector.
        "language_models": {
          "openai": {
            "api_url": "\(baseURLString)",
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
        """
    }

    init(health: HealthClient = HealthClient(), configStore: ConfigStore = ConfigStore()) {
        self.health = health
        self.configStore = configStore
        reloadFromDisk()
    }

    func reloadFromDisk() {
        config = (try? configStore.load()) ?? .default
        hasAPIKey = ((try? KeychainStore.loadAPIKey())?.isEmpty == false)
        if config.authMode == .oauth {
            try? configStore.syncOAuthTokensFromEnvToKeychain()
        }
        if let tokens = try? KeychainStore.loadOAuthTokens() {
            hasOAuthSession = tokens.hasUsableSession
        } else {
            hasOAuthSession = false
        }
    }

    /// Persist `config` to disk and refresh in-memory state.
    func saveConfig(_ newConfig: ConnectorConfig) throws {
        try configStore.save(newConfig)
        config = newConfig
    }

    /// Change auth mode, rewrite env for the new mode, optionally restart agent.
    func setAuthMode(_ mode: AuthMode, restartIfRunning: Bool = true) async throws {
        var next = config
        next.authMode = mode
        try saveConfig(next)
        let apiKey = try? KeychainStore.loadAPIKey()
        let oauth = try? KeychainStore.loadOAuthTokens()
        try configStore.writeEnvFile(authMode: mode, apiKey: apiKey, oauth: oauth)
        reloadFromDisk()
        if restartIfRunning, wantsRunning || status.isConnected || status == .starting {
            await stop()
            if hasActiveCredentials {
                await start()
            }
        }
    }

    /// Write env from Keychain for current mode (after save key / sign-in).
    func rewriteEnvFromKeychain() throws {
        let apiKey = try? KeychainStore.loadAPIKey()
        let oauth = try? KeychainStore.loadOAuthTokens()
        try configStore.writeEnvFile(authMode: config.authMode, apiKey: apiKey, oauth: oauth)
        reloadFromDisk()
    }

    // MARK: - Lifecycle (sleep / wake)

    /// Start health polling and sleep/wake observers. Call once at app launch.
    func beginLifecycleObservers() {
        observeSystemWake()
        startPolling()
        Task { await adoptExistingServiceIfNeeded() }
    }

    /// If the LaunchAgent is already healthy (or loaded), keep treating it as user-intended.
    func adoptExistingServiceIfNeeded() async {
        await refreshHealth(allowRecover: false)
        if status.isConnected {
            wantsRunning = true
            return
        }
        // Agent may be loaded but not yet answering after a cold start / wake.
        if ServiceController().isAgentLoaded(), hasActiveCredentials {
            wantsRunning = true
            await recoverIfNeeded(reason: "adopt")
        }
    }

    private func observeSystemWake() {
        let center = NSWorkspace.shared.notificationCenter
        if wakeObserver == nil {
            wakeObserver = center.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    await self?.handleSystemWake()
                }
            }
        }
        if screensDidWakeObserver == nil {
            screensDidWakeObserver = center.addObserver(
                forName: NSWorkspace.screensDidWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    await self?.handleSystemWake()
                }
            }
        }
    }

    /// After sleep/power-save, wait for the stack to settle, then restart if needed.
    func handleSystemWake() async {
        // Network and launchd can lag a moment after lid-open / power-save exit.
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        consecutiveHealthFailures = 0
        await refreshHealth(allowRecover: true)
        if wantsRunning, !status.isConnected, case .starting = status {
            return
        }
        if wantsRunning, !status.isConnected {
            await recoverIfNeeded(reason: "wake")
        }
    }

    // MARK: - Polling

    func startPolling(intervalNanoseconds: UInt64 = 10_000_000_000) {
        stopPolling()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshHealth(allowRecover: true)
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
        await refreshHealth(allowRecover: true)
    }

    /// - Parameter allowRecover: When true and `wantsRunning`, restart the agent after repeated failures.
    func refreshHealth(allowRecover: Bool) async {
        if case .starting = status { return }
        if isRecovering { return }

        let ok = await health.check(url: config.healthURL)
        if ok {
            consecutiveHealthFailures = 0
            status = .connected
            lastError = nil
            // Do not set wantsRunning here — that is owned by start()/stop()/adopt.
            // (A late /healthz after Stop must not re-arm auto-recovery.)
            return
        }

        consecutiveHealthFailures += 1
        guard consecutiveHealthFailures >= Self.healthFailureThreshold else {
            // Tolerate a single blip (common right as the Mac sleeps / wakes).
            return
        }

        if wantsRunning, allowRecover {
            await recoverIfNeeded(reason: "health")
            return
        }

        if case .connected = status {
            status = .stopped
        }
        // leave .error and .stopped alone when not connected
    }

    /// Reinstall/bootstrap the LaunchAgent when we expect it to be up but `/healthz` fails.
    func recoverIfNeeded(reason: String) async {
        guard wantsRunning else { return }
        guard hasActiveCredentials else { return }
        guard !isRecovering else { return }
        if case .starting = status { return }

        isRecovering = true
        defer { isRecovering = false }

        // Surface a brief "starting" so the menu bar doesn't look dead during recovery.
        status = .starting
        lastError = nil
        consecutiveHealthFailures = 0

        // Reuse start() path (rewrites plist + bootout/bootstrap).
        // Preserve wantsRunning across the internal flow.
        wantsRunning = true
        await start(markWantsRunning: true)

        _ = reason // reserved for future logging
    }

    // MARK: - Start / stop

    func start() async {
        await start(markWantsRunning: true)
    }

    private func start(markWantsRunning: Bool) async {
        let token = UUID()
        startGeneration = token

        if markWantsRunning {
            wantsRunning = true
        }

        reloadFromDisk()
        guard hasActiveCredentials else {
            guard startGeneration == token else { return }
            let msg = credentialsHint
            status = .error(msg)
            lastError = msg
            // Credentials missing: do not keep hammering recovery.
            wantsRunning = false
            return
        }
        status = .starting
        lastError = nil
        do {
            try await ServiceController().installAndStart(config: config)
            for _ in 0 ..< 30 {
                guard startGeneration == token else { return }
                if await health.check(url: config.healthURL) {
                    guard startGeneration == token else { return }
                    consecutiveHealthFailures = 0
                    status = .connected
                    lastError = nil
                    return
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            guard startGeneration == token else { return }
            status = .error("Timed out waiting for health check")
            lastError = "Timed out waiting for health check"
        } catch {
            guard startGeneration == token else { return }
            status = .error(error.localizedDescription)
            lastError = error.localizedDescription
        }
    }

    func stop() async {
        // Cancel any in-flight start() so it cannot set .connected/.error afterwards.
        startGeneration = UUID()
        wantsRunning = false
        consecutiveHealthFailures = 0
        do {
            try await ServiceController().stop()
            status = .stopped
            lastError = nil
        } catch {
            status = .error(error.localizedDescription)
            lastError = error.localizedDescription
        }
    }
}
