import AppKit
import SwiftUI

struct AccountSettingsPane: View {
    @State private var store = AppServices.store
    @State private var apiKey: String = ""
    @State private var message: String?
    @State private var isSigningIn = false

    var body: some View {
        Form {
            Section("Authentication") {
                Picker("Mode", selection: authModeBinding) {
                    ForEach(AuthMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Text(modeCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if store.config.authMode == .oauth {
                Section("SuperGrok / X Premium") {
                    LabeledContent("Status") {
                        Text(oauthStatusText)
                            .foregroundStyle(store.hasOAuthSession ? .primary : .secondary)
                    }

                    HStack(spacing: 8) {
                        Button(store.hasOAuthSession ? "Sign in again…" : "Sign in with xAI…") {
                            Task { await signIn() }
                        }
                        .disabled(isSigningIn)
                        .keyboardShortcut(.defaultAction)

                        if isSigningIn {
                            ProgressView()
                                .controlSize(.small)
                        }

                        if store.hasOAuthSession {
                            Button("Sign out") {
                                signOut()
                            }
                        }
                    }

                    Text("Opens your browser to accounts.x.ai. Usage is billed to your SuperGrok or X Premium subscription, not a separate API key.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let message {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Section("xAI API Key") {
                    SecureField("API key", text: $apiKey)
                        .textFieldStyle(.roundedBorder)

                    Text("Stored in the Keychain and written to ~/.config/supergrok-zed/env for the LaunchAgent. Pay-per-token billing on console.x.ai.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        Button("Save") { saveAPIKey() }
                            .keyboardShortcut(.defaultAction)

                        Button("Clear") { clearAPIKey() }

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
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 8, for: .scrollContent)
        .onAppear {
            store.reloadFromDisk()
            apiKey = (try? KeychainStore.loadAPIKey()) ?? ""
            message = nil
        }
    }

    private var authModeBinding: Binding<AuthMode> {
        Binding(
            get: { store.config.authMode },
            set: { newMode in
                Task {
                    do {
                        try await store.setAuthMode(newMode)
                        message = "Mode set to \(newMode.displayName)."
                    } catch {
                        message = error.localizedDescription
                    }
                }
            }
        )
    }

    private var modeCaption: String {
        switch store.config.authMode {
        case .oauth:
            return "Only OAuth is used while this mode is selected. Your API key is kept but ignored."
        case .apiKey:
            return "Only the API key is used while this mode is selected. OAuth tokens are kept but ignored."
        }
    }

    private var oauthStatusText: String {
        if isSigningIn { return "Signing in…" }
        if store.hasOAuthSession { return "Signed in" }
        return "Signed out"
    }

    private func signIn() async {
        isSigningIn = true
        message = "Complete sign-in in your browser…"
        defer { isSigningIn = false }
        do {
            let tokens = try await XAIOAuthClient.signIn()
            try KeychainStore.saveOAuthTokens(tokens)
            var cfg = store.config
            cfg.authMode = .oauth
            try store.saveConfig(cfg)
            try store.rewriteEnvFromKeychain()
            message = "Signed in. You can start the connector."
            if store.status.isConnected {
                await store.stop()
                await store.start()
            }
        } catch {
            message = error.localizedDescription
        }
    }

    private func signOut() {
        do {
            try KeychainStore.deleteOAuthTokens()
            try store.rewriteEnvFromKeychain()
            message = "Signed out."
            Task {
                if store.config.authMode == .oauth, store.status.isConnected {
                    await store.stop()
                }
            }
        } catch {
            message = error.localizedDescription
        }
    }

    private func saveAPIKey() {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if trimmed.isEmpty {
                try KeychainStore.deleteAPIKey()
            } else {
                try KeychainStore.saveAPIKey(trimmed)
            }
            var cfg = store.config
            cfg.authMode = .apiKey
            try store.saveConfig(cfg)
            try store.rewriteEnvFromKeychain()
            message = trimmed.isEmpty ? "API key cleared." : "API key saved."
            Task {
                if store.status.isConnected {
                    await store.stop()
                    if store.hasActiveCredentials {
                        await store.start()
                    }
                }
            }
        } catch {
            message = error.localizedDescription
        }
    }

    private func clearAPIKey() {
        apiKey = ""
        do {
            try KeychainStore.deleteAPIKey()
            try store.rewriteEnvFromKeychain()
            message = "API key cleared."
            Task {
                if store.config.authMode == .apiKey, store.status.isConnected {
                    await store.stop()
                }
            }
        } catch {
            message = error.localizedDescription
        }
    }
}
