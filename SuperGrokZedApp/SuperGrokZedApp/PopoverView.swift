import AppKit
import SwiftUI

struct PopoverView: View {
    @Bindable var store: ServiceStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if !store.hasAPIKey {
                Text("Add an API key in Settings before starting.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button(store.status.isConnected || store.status == .starting ? "Stop" : "Start") {
                    Task {
                        if store.status.isConnected || store.status == .starting {
                            await store.stop()
                        } else {
                            await store.start()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!store.hasAPIKey && !store.status.isConnected)
                .keyboardShortcut(.defaultAction)
                .accessibilityLabel(
                    store.status.isConnected || store.status == .starting
                        ? "Stop connector"
                        : "Start connector"
                )

                if store.status == .starting {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Starting connector")
                }
            }
            if case .error(let msg) = store.status {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .accessibilityLabel("Error: \(msg)")
            }
            Divider()
            Button("Settings…") {
                SettingsWindowController.show(tab: .account)
            }
            .accessibilityLabel("Open Settings")
            Button("Open xAI Console") {
                NSWorkspace.shared.open(URL(string: "https://console.x.ai")!)
            }
            .accessibilityLabel("Open xAI Console in browser")
            Button("Open GitHub") {
                NSWorkspace.shared.open(URL(string: "https://github.com/andypduk/supergrok-zed")!)
            }
            .accessibilityLabel("Open SuperGrok for Zed on GitHub")
            Button("Copy base URL") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(store.baseURLString, forType: .string)
            }
            .accessibilityLabel("Copy base URL to clipboard")
            Button("Copy Zed settings snippet") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(store.zedSnippet, forType: .string)
            }
            .accessibilityLabel("Copy Zed settings snippet to clipboard")
            Divider()
            Text(store.baseURLString)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .accessibilityLabel("Base URL \(store.baseURLString)")
            Button("Quit SuperGrok for Zed") {
                NSApp.terminate(nil)
            }
            .accessibilityLabel("Quit SuperGrok for Zed")
        }
        .padding(16)
        .frame(width: 320)
        .onAppear {
            store.reloadFromDisk()
            store.setPopoverPolling(true)
            Task { await store.refreshHealth() }
        }
        .onDisappear {
            store.setPopoverPolling(false)
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("SuperGrok for Zed").font(.headline)
                Text(store.status.title)
                    .font(.subheadline)
                    .foregroundStyle(statusColor)
            }
            Spacer()
            Image(store.status.menuBarImageName)
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 28, height: 28)
                .foregroundStyle(statusColor)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("SuperGrok for Zed, \(store.status.title)")
    }

    private var statusColor: Color {
        switch store.status {
        case .connected: .green
        case .error: .orange
        case .starting: .secondary
        case .stopped: .secondary
        }
    }
}
