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
        if restartIfRunning, status.isConnected || status == .starting {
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

    func start() async {
        let token = UUID()
        startGeneration = token

        reloadFromDisk()
        guard hasActiveCredentials else {
            guard startGeneration == token else { return }
            let msg = credentialsHint
            status = .error(msg)
            lastError = msg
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
