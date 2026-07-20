import AppKit
import SwiftUI

struct AdvancedSettingsPane: View {
    @State private var store = AppServices.store
    @State private var upstream: String = ""
    @State private var requestTimeout: String = ""
    @State private var connectTimeout: String = ""
    @State private var maxRetries: String = ""
    @State private var logLevel: String = "info"
    @State private var logPrompts: Bool = false
    @State private var message: String?

    private let logLevels = ["debug", "info", "warning", "error"]
    /// MVP: always loopback. Remote bind requires CLI `SUPERGROK_ZED_ALLOW_REMOTE=1`.
    private let lockedHost = "127.0.0.1"

    var body: some View {
        Form {
            Section("Network") {
                LabeledContent("Host") {
                    Text(lockedHost)
                        .fontDesign(.monospaced)
                        .foregroundStyle(.secondary)
                }
                Text("Bound to loopback only. Remote bind is not available in the app (use CLI with SUPERGROK_ZED_ALLOW_REMOTE=1).")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                TextField("Upstream URL", text: $upstream)
                    .textFieldStyle(.roundedBorder)
                    .fontDesign(.monospaced)

                TextField("Request timeout (s)", text: $requestTimeout)
                    .textFieldStyle(.roundedBorder)

                TextField("Connect timeout (s)", text: $connectTimeout)
                    .textFieldStyle(.roundedBorder)

                TextField("Max retries", text: $maxRetries)
                    .textFieldStyle(.roundedBorder)
            }

            Section("Logging") {
                Picker("Log level", selection: $logLevel) {
                    ForEach(logLevels, id: \.self) { level in
                        Text(level).tag(level)
                    }
                }
                .pickerStyle(.menu)

                Toggle(isOn: $logPrompts) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Log prompts")
                        Text("Include request prompt bodies in connector logs.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
            }

            Section("Files") {
                Button("Reveal Config in Finder") {
                    revealConfig()
                }
                Button("Reveal Logs in Finder") {
                    revealLogs()
                }
            }

            Section {
                HStack {
                    Button("Save") { save() }
                        .keyboardShortcut(.defaultAction)
                    if let message {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 8, for: .scrollContent)
        .onAppear(perform: load)
    }

    private func load() {
        store.reloadFromDisk()
        let c = store.config
        upstream = c.upstream
        requestTimeout = stringFromDouble(c.requestTimeoutS)
        connectTimeout = stringFromDouble(c.connectTimeoutS)
        maxRetries = String(c.maxRetries)
        logLevel = c.logLevel
        logPrompts = c.logPrompts
        message = nil
    }

    private func save() {
        guard let requestTimeoutS = Double(requestTimeout.trimmingCharacters(in: .whitespacesAndNewlines)),
              let connectTimeoutS = Double(connectTimeout.trimmingCharacters(in: .whitespacesAndNewlines)),
              let retries = Int(maxRetries.trimmingCharacters(in: .whitespacesAndNewlines)),
              retries >= 0
        else {
            message = "Check timeout and retry values."
            return
        }

        var config = store.config
        // Host is locked to loopback in the app UI (no 0.0.0.0 / ::).
        config.host = lockedHost
        var up = upstream.trimmingCharacters(in: .whitespacesAndNewlines)
        if up.hasSuffix("/") { up = String(up.dropLast()) }
        config.upstream = up
        config.requestTimeoutS = requestTimeoutS
        config.connectTimeoutS = connectTimeoutS
        config.maxRetries = retries
        config.logLevel = logLevel
        config.logPrompts = logPrompts

        do {
            try store.saveConfig(config)
            message = "Saved."
        } catch {
            message = error.localizedDescription
        }
    }

    private func revealConfig() {
        let url = store.configStore.configFileURL
        let dir = store.configStore.configDirectory
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            try? store.configStore.ensureDefaultsIfMissing()
            if FileManager.default.fileExists(atPath: url.path) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } else {
                NSWorkspace.shared.open(dir)
            }
        }
    }

    private func revealLogs() {
        let logs = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/supergrok-zed", isDirectory: true)
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        NSWorkspace.shared.open(logs)
    }

    private func stringFromDouble(_ value: Double) -> String {
        if value.rounded() == value {
            return String(Int(value))
        }
        return String(value)
    }
}
