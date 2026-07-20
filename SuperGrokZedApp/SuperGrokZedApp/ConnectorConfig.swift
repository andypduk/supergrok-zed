import Foundation

enum AuthMode: String, Equatable, Sendable, CaseIterable {
    case apiKey = "api_key"
    case oauth = "oauth"

    var displayName: String {
        switch self {
        case .apiKey: return "API key"
        case .oauth: return "Subscription (OAuth)"
        }
    }
}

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
    var authMode: AuthMode
    var aliases: [String: String]

    static let `default` = ConnectorConfig(
        host: "127.0.0.1",
        port: 8787,
        defaultModel: "grok-4.5",
        upstream: "https://api.x.ai/v1",
        requestTimeoutS: 600,
        connectTimeoutS: 10,
        maxRetries: 2,
        logLevel: "info",
        logPrompts: false,
        authMode: .apiKey,
        aliases: [
            "supergrok": "grok-4.5",
            "grok": "grok-4.5",
        ]
    )

    var healthURL: URL {
        URL(string: "http://\(host):\(port)/healthz")!
    }

    var openAIBaseURLString: String {
        "http://\(host):\(port)/v1"
    }
}

struct OAuthTokens: Equatable, Sendable, Codable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: TimeInterval

    var isExpired: Bool {
        Date().timeIntervalSince1970 >= (expiresAt - 60)
    }

    var hasUsableSession: Bool {
        !accessToken.isEmpty && !refreshToken.isEmpty
    }
}
