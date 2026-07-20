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
