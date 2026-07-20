import AppKit
import SwiftUI

struct PopoverView: View {
    @Bindable var store: ServiceStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("SuperGrok for Zed")
                    .font(.headline)
                Spacer()
                Text(store.status.title)
                    .font(.subheadline)
                    .foregroundStyle(store.status.isConnected ? .green : .secondary)
            }
            Text("Connector controls will appear here.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Divider()
            Button("Settings…") {
                SettingsWindowController.show(tab: .general)
            }
            Button("Quit SuperGrok for Zed") {
                NSApplication.shared.terminate(nil)
            }
        }
        .padding(16)
        .frame(width: 320)
    }
}
