import Foundation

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
