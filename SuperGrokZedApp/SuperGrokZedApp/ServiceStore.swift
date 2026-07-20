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

    private let health: HealthClient
    let configStore: ConfigStore
    private var pollTask: Task<Void, Never>?
    /// Invalidated by `stop()` so in-flight `start()` cannot clobber status.
    private var startGeneration = UUID()

    var baseURLString: String { config.openAIBaseURLString }

    /// Copyable Zed `settings.json` fragment using the current base URL / port.
    var zedSnippet: String {
        """
        {
          "language_models": {
            "openai": {
              "api_url": "\(baseURLString)",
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
    }

    /// Persist `config` to disk and refresh in-memory state.
    func saveConfig(_ newConfig: ConnectorConfig) throws {
        try configStore.save(newConfig)
        config = newConfig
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
        guard let key = try? KeychainStore.loadAPIKey(), !key.isEmpty else {
            guard startGeneration == token else { return }
            status = .error("Add an API key in Settings")
            lastError = "Add an API key in Settings"
            return
        }
        status = .starting
        lastError = nil
        do {
            try await ServiceController().installAndStart(config: config, apiKey: key)
            for _ in 0..<30 {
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
