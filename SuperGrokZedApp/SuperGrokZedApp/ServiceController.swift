import Darwin
import Foundation

enum ServiceError: LocalizedError, Equatable {
    case missingBundle
    case missingCredentials(String)
    case launchctlFailed(status: Int32, detail: String)

    var errorDescription: String? {
        switch self {
        case .missingBundle:
            return "Bundled connector is missing. Run scripts/bundle-connector.sh to place Resources/connector, then rebuild the app."
        case .missingCredentials(let message):
            return message
        case let .launchctlFailed(status, detail):
            let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return "launchctl failed with exit status \(status)."
            }
            return "launchctl failed (\(status)): \(trimmed)"
        }
    }
}

struct ServiceController: Sendable {
    static let agentLabel = "com.supergrok.zed.connector"

    private var domain: String {
        "gui/\(getuid())"
    }

    private var domainTarget: String {
        "\(domain)/\(Self.agentLabel)"
    }

    // MARK: - Bundle paths

    func connectorRoot() throws -> URL {
        guard let res = Bundle.main.resourceURL?
            .appendingPathComponent("connector", isDirectory: true)
        else {
            throw ServiceError.missingBundle
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: res.path, isDirectory: &isDir),
              isDir.boolValue
        else {
            throw ServiceError.missingBundle
        }
        return res
    }

    func bundledPythonURL() throws -> URL {
        let root = try connectorRoot()
        let python = root.appendingPathComponent("bin/python3")
        guard FileManager.default.isExecutableFile(atPath: python.path) else {
            throw ServiceError.missingBundle
        }
        return python
    }

    /// Prefer `bin/python3 -m supergrok_zed serve` (avoids venv shebang scripts).
    /// Fallback: `bin/python`, then console entrypoint `bin/supergrok-zed`.
    func bundledServeCommand() throws -> (executable: URL, arguments: [String]) {
        let root = try connectorRoot()
        let moduleArgs = ["-m", "supergrok_zed", "serve"]
        for name in ["bin/python3", "bin/python"] {
            let python = root.appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: python.path) {
                return (python, moduleArgs)
            }
        }
        let script = root.appendingPathComponent("bin/supergrok-zed")
        if FileManager.default.isExecutableFile(atPath: script.path) {
            return (script, ["serve"])
        }
        throw ServiceError.missingBundle
    }

    func launchAgentPlistURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents")
            .appendingPathComponent("\(Self.agentLabel).plist")
    }

    func logsDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/supergrok-zed")
    }

    // MARK: - Plist

    /// Renders LaunchAgent plist XML. Host/port are exported so the agent matches app config.
    func renderPlist(
        executable: URL,
        arguments: [String],
        envFile: URL,
        logsDir: URL,
        host: String = ConnectorConfig.default.host,
        port: Int = ConnectorConfig.default.port
    ) -> String {
        let bashCmd = bashCommand(
            executable: executable,
            arguments: arguments,
            envFile: envFile,
            host: host,
            port: port
        )
        let stdout = logsDir.appendingPathComponent("stdout.log").path
        let stderr = logsDir.appendingPathComponent("stderr.log").path

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>Label</key>
          <string>\(xmlEscape(Self.agentLabel))</string>
          <key>ProgramArguments</key>
          <array>
            <string>/bin/bash</string>
            <string>-lc</string>
            <string>\(xmlEscape(bashCmd))</string>
          </array>
          <key>RunAtLoad</key>
          <true/>
          <key>KeepAlive</key>
          <true/>
          <!-- Faster relaunch if the process dies during/after sleep. -->
          <key>ThrottleInterval</key>
          <integer>5</integer>
          <!-- Prefer staying runnable across App Nap / power-save throttling. -->
          <key>ProcessType</key>
          <string>Standard</string>
          <key>StandardOutPath</key>
          <string>\(xmlEscape(stdout))</string>
          <key>StandardErrorPath</key>
          <string>\(xmlEscape(stderr))</string>
        </dict>
        </plist>
        """
    }

    func bashCommand(
        executable: URL,
        arguments: [String],
        envFile: URL,
        host: String,
        port: Int
    ) -> String {
        let argsJoined = arguments.map(shellDoubleQuote).joined(separator: " ")
        let argsSuffix = argsJoined.isEmpty ? "" : " \(argsJoined)"
        return
            "set -a; source \(shellDoubleQuote(envFile.path)); set +a; "
            + "export SUPERGROK_ZED_HOST=\(shellDoubleQuote(host)); "
            + "export SUPERGROK_ZED_PORT=\(shellDoubleQuote(String(port))); "
            + "exec \(shellDoubleQuote(executable.path))\(argsSuffix)"
    }

    // MARK: - Lifecycle

    func installAndStart(config: ConnectorConfig) async throws {
        let configStore = ConfigStore()
        try configStore.ensureDefaultsIfMissing()
        try configStore.save(config)

        let apiKey = try? KeychainStore.loadAPIKey()
        let oauth = try? KeychainStore.loadOAuthTokens()

        switch config.authMode {
        case .apiKey:
            guard let apiKey, !apiKey.isEmpty else {
                throw ServiceError.missingCredentials("Add an API key in Settings")
            }
        case .oauth:
            guard let oauth, oauth.hasUsableSession else {
                throw ServiceError.missingCredentials("Sign in with xAI in Settings")
            }
        }

        try configStore.writeEnvFile(authMode: config.authMode, apiKey: apiKey, oauth: oauth)

        let command = try bundledServeCommand()
        let logsDir = logsDirectory()
        try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

        let plistURL = launchAgentPlistURL()
        try FileManager.default.createDirectory(
            at: plistURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let xml = renderPlist(
            executable: command.executable,
            arguments: command.arguments,
            envFile: configStore.envFileURL,
            logsDir: logsDir,
            host: config.host,
            port: config.port
        )
        try xml.write(to: plistURL, atomically: true, encoding: .utf8)

        // Idempotent unload if already loaded.
        try? runLaunchctl(["bootout", domainTarget], allowFailure: true)
        try runLaunchctl(["bootstrap", domain, plistURL.path], allowFailure: false)
    }

    func stop() async throws {
        try runLaunchctl(["bootout", domainTarget], allowFailure: true)
    }

    func isAgentLoaded() -> Bool {
        do {
            try runLaunchctl(["print", domainTarget], allowFailure: false)
            return true
        } catch {
            return false
        }
    }

    // MARK: - launchctl

    @discardableResult
    func runLaunchctl(_ args: [String], allowFailure: Bool) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = args
        let errPipe = Pipe()
        let outPipe = Pipe()
        process.standardError = errPipe
        process.standardOutput = outPipe
        try process.run()
        process.waitUntilExit()
        let status = process.terminationStatus
        if status != 0, !allowFailure {
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let detail = String(data: errData + outData, encoding: .utf8) ?? ""
            throw ServiceError.launchctlFailed(status: status, detail: detail)
        }
        return status
    }

    // MARK: - Escaping

    private func shellDoubleQuote(_ value: String) -> String {
        "\"\(value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\""
    }

    private func xmlEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
