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
