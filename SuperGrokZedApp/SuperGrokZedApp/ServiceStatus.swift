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

    /// Asset catalog template images (Z + lightning, monochrome).
    var menuBarImageName: String {
        switch self {
        case .connected: "MenuBarIconOn"
        case .error: "MenuBarIcon"
        case .stopped, .starting: "MenuBarIcon"
        }
    }

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

