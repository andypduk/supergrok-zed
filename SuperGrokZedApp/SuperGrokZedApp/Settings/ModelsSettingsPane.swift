import SwiftUI

struct ModelsSettingsPane: View {
    @State private var store = AppServices.store
    @State private var defaultModel: String = ""
    @State private var aliases: [(id: UUID, name: String, target: String)] = []
    @State private var newName: String = ""
    @State private var newTarget: String = ""
    @State private var message: String?

    var body: some View {
        Form {
            Section("Default model") {
                TextField("Default model", text: $defaultModel)
                    .textFieldStyle(.roundedBorder)
                    .fontDesign(.monospaced)
            }

            Section("Aliases") {
                if aliases.isEmpty {
                    Text("No aliases configured.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(aliases, id: \.id) { row in
                        HStack {
                            Text(row.name)
                                .fontDesign(.monospaced)
                            Image(systemName: "arrow.right")
                                .foregroundStyle(.tertiary)
                            Text(row.target)
                                .fontDesign(.monospaced)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button(role: .destructive) {
                                aliases.removeAll { $0.id == row.id }
                            } label: {
                                Image(systemName: "minus.circle.fill")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }

                HStack(spacing: 8) {
                    TextField("Name", text: $newName)
                        .textFieldStyle(.roundedBorder)
                        .fontDesign(.monospaced)
                    TextField("Target", text: $newTarget)
                        .textFieldStyle(.roundedBorder)
                        .fontDesign(.monospaced)
                    Button("Add") { addAlias() }
                        .disabled(
                            newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || newTarget.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        )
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
        defaultModel = store.config.defaultModel
        aliases = store.config.aliases.keys.sorted().map { key in
            (id: UUID(), name: key, target: store.config.aliases[key] ?? "")
        }
        message = nil
    }

    private func addAlias() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = newTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !target.isEmpty else { return }
        if let idx = aliases.firstIndex(where: { $0.name == name }) {
            aliases[idx].target = target
        } else {
            aliases.append((id: UUID(), name: name, target: target))
        }
        newName = ""
        newTarget = ""
    }

    private func save() {
        var config = store.config
        config.defaultModel = defaultModel.trimmingCharacters(in: .whitespacesAndNewlines)
        var map: [String: String] = [:]
        for row in aliases {
            let name = row.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let target = row.target.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !target.isEmpty else { continue }
            map[name] = target
        }
        config.aliases = map
        do {
            try store.saveConfig(config)
            message = "Saved."
        } catch {
            message = error.localizedDescription
        }
    }
}
