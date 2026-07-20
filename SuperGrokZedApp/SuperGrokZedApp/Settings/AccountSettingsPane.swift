import AppKit
import SwiftUI

struct AccountSettingsPane: View {
    @State private var store = AppServices.store
    @State private var apiKey: String = ""
    @State private var message: String?

    var body: some View {
        Form {
            Section("xAI API Key") {
                SecureField("API key", text: $apiKey)
                    .textFieldStyle(.roundedBorder)

                Text("Stored in the Keychain and written to ~/.config/supergrok-zed/env for the LaunchAgent.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Button("Save") { save() }
                        .keyboardShortcut(.defaultAction)

                    Button("Clear") { clear() }

                    Button("Get API key…") {
                        if let url = URL(string: "https://console.x.ai") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }

                if let message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 8, for: .scrollContent)
        .onAppear {
            apiKey = (try? KeychainStore.loadAPIKey()) ?? ""
            message = nil
        }
    }

    private func save() {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if trimmed.isEmpty {
                try KeychainStore.deleteAPIKey()
                try store.configStore.writeEnvFile(apiKey: "")
                store.hasAPIKey = false
                message = "API key cleared."
            } else {
                try KeychainStore.saveAPIKey(trimmed)
                try store.configStore.writeEnvFile(apiKey: trimmed)
                store.hasAPIKey = true
                message = "API key saved."
            }
        } catch {
            message = error.localizedDescription
        }
    }

    private func clear() {
        apiKey = ""
        do {
            try KeychainStore.deleteAPIKey()
            try store.configStore.writeEnvFile(apiKey: "")
            store.hasAPIKey = false
            message = "API key cleared."
        } catch {
            message = error.localizedDescription
        }
    }
}
