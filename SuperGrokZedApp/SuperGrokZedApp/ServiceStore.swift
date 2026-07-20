import Foundation
import Observation

@MainActor
@Observable
final class ServiceStore {
    var status: ServiceStatus = .stopped
    var lastError: String?
    var config: ConnectorConfig = .default
    var hasAPIKey: Bool = false

    private let health: HealthClient
    private let configStore: ConfigStore
    private var pollTask: Task<Void, Never>?

    var baseURLString: String { config.openAIBaseURLString }

    init(health: HealthClient = HealthClient(), configStore: ConfigStore = ConfigStore()) {
        self.health = health
        self.configStore = configStore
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

    func start() async {
        status = .starting
        // Wired in later tasks
        status = .error("Service not wired yet")
    }

    func stop() async {
        status = .stopped
    }
}
