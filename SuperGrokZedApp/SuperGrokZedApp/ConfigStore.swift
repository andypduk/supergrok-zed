import Foundation

struct ConfigStore {
    var configDirectory: URL
    var configFileURL: URL
    var envFileURL: URL

    init(configDirectory: URL? = nil) {
        if let configDirectory {
            self.configDirectory = configDirectory
        } else {
            self.configDirectory = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".config/supergrok-zed")
        }
        self.configFileURL = self.configDirectory.appendingPathComponent("config.toml")
        self.envFileURL = self.configDirectory.appendingPathComponent("env")
    }

    func load() throws -> ConnectorConfig {
        guard FileManager.default.fileExists(atPath: configFileURL.path) else {
            return .default
        }
        let text = try String(contentsOf: configFileURL, encoding: .utf8)
        return Self.parse(text)
    }

    func save(_ config: ConnectorConfig) throws {
        try FileManager.default.createDirectory(at: configDirectory, withIntermediateDirectories: true)
        let body = Self.render(config)
        try body.write(to: configFileURL, atomically: true, encoding: .utf8)
    }

    func writeEnvFile(apiKey: String) throws {
        try FileManager.default.createDirectory(at: configDirectory, withIntermediateDirectories: true)
        // Single-quoted for bash `source` safety: embed ' as '\'' 
        let escaped = apiKey.replacingOccurrences(of: "'", with: "'\\''")
        let body = "XAI_API_KEY='\(escaped)'\n"
        try body.write(to: envFileURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: envFileURL.path
        )
    }

    /// Write default `config.toml` if missing (like Python `init-config`).
    func ensureDefaultsIfMissing() throws {
        try FileManager.default.createDirectory(at: configDirectory, withIntermediateDirectories: true)
        guard !FileManager.default.fileExists(atPath: configFileURL.path) else { return }
        try save(.default)
    }

    // MARK: - TOML (known keys only)

    static func render(_ config: ConnectorConfig) -> String {
        var lines: [String] = [
            "# SuperGrok Zed Connector",
            "host = \(tomlString(config.host))",
            "port = \(config.port)",
            "default_model = \(tomlString(config.defaultModel))",
            "upstream = \(tomlString(config.upstream))",
            "request_timeout_s = \(tomlNumber(config.requestTimeoutS))",
            "connect_timeout_s = \(tomlNumber(config.connectTimeoutS))",
            "max_retries = \(config.maxRetries)",
            "log_level = \(tomlString(config.logLevel))",
            "log_prompts = \(config.logPrompts ? "true" : "false")",
            "",
            "[aliases]",
        ]
        for key in config.aliases.keys.sorted() {
            if let value = config.aliases[key] {
                lines.append("\(key) = \(tomlString(value))")
            }
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }

    static func parse(_ text: String) -> ConnectorConfig {
        var config = ConnectorConfig.default
        var inAliases = false
        // Match Python load_settings: start from default aliases, then merge file.
        var aliases = config.aliases

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") {
                continue
            }
            if line.hasPrefix("[") {
                inAliases = line == "[aliases]" || line.hasPrefix("[aliases]")
                continue
            }

            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            let valueRaw = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            let value = unquote(valueRaw)

            if inAliases {
                aliases[key] = value
                continue
            }

            switch key {
            case "host":
                config.host = value
            case "port":
                if let n = Int(value) { config.port = n }
            case "default_model":
                config.defaultModel = value
            case "upstream":
                config.upstream = value.hasSuffix("/") ? String(value.dropLast()) : value
            case "request_timeout_s":
                if let n = Double(value) { config.requestTimeoutS = n }
            case "connect_timeout_s":
                if let n = Double(value) { config.connectTimeoutS = n }
            case "max_retries":
                if let n = Int(value) { config.maxRetries = n }
            case "log_level":
                config.logLevel = value
            case "log_prompts":
                config.logPrompts = parseBool(value)
            default:
                break
            }
        }

        config.aliases = aliases
        return config
    }

    private static func tomlString(_ value: String) -> String {
        "\"\(value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\""
    }

    private static func tomlNumber(_ value: Double) -> String {
        if value.rounded() == value, value >= Double(Int.min), value <= Double(Int.max) {
            return String(Int(value))
        }
        return String(value)
    }

    private static func unquote(_ raw: String) -> String {
        var s = raw
        if (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")),
           s.count >= 2
        {
            s = String(s.dropFirst().dropLast())
            s = s.replacingOccurrences(of: "\\\"", with: "\"")
                .replacingOccurrences(of: "\\\\", with: "\\")
        }
        return s
    }

    private static func parseBool(_ value: String) -> Bool {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["1", "true", "yes", "on"].contains(v)
    }
}
