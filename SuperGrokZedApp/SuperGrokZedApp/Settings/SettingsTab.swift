import Foundation

enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case account
    case models
    case advanced
    case about

    var id: Self { self }

    var title: String {
        switch self {
        case .general: "General"
        case .account: "Account"
        case .models: "Models"
        case .advanced: "Advanced"
        case .about: "About"
        }
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .account: "key"
        case .models: "cpu"
        case .advanced: "slider.horizontal.3"
        case .about: "info.circle"
        }
    }
}
