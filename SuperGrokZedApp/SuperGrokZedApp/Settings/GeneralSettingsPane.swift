import SwiftUI

struct GeneralSettingsPane: View {
    @State private var store = AppServices.store
    @State private var portText: String = ""
    @State private var message: String?

    var body: some View {
        Form {
            Section("Connector") {
                LabeledContent("Host") {
                    Text("127.0.0.1")
                        .foregroundStyle(.secondary)
                        .fontDesign(.monospaced)
                }

                TextField("Port", text: $portText)
                    .textFieldStyle(.roundedBorder)
                    #if os(macOS)
                    .onSubmit { save() }
                    #endif

                Text("The LaunchAgent KeepAlive setting keeps the connector running after Start, even if you quit this app.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
        portText = String(store.config.port)
        message = nil
    }

    private func save() {
        guard let port = Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)),
              (1 ... 65535).contains(port)
        else {
            message = "Enter a valid port (1–65535)."
            return
        }
        var config = store.config
        config.port = port
        do {
            try store.saveConfig(config)
            message = "Saved."
        } catch {
            message = error.localizedDescription
        }
    }
}
