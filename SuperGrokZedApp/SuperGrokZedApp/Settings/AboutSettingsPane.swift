import AppKit
import SwiftUI

struct AboutSettingsPane: View {
    private var versionText: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        switch (version, build) {
        case let (v?, b?): return "Version \(v) (\(b))"
        case let (v?, nil): return "Version \(v)"
        default: return "Version 0.1.0"
        }
    }

    var body: some View {
        Form {
            Section {
                HStack(alignment: .center, spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 72, height: 72)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("SuperGrok for Zed")
                            .font(.title.bold())

                        Text(versionText)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        Text("Menu bar control for the SuperGrok Zed connector.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("Links") {
                Link("xAI Console", destination: URL(string: "https://console.x.ai")!)
                Link(
                    "GitHub Repository",
                    destination: URL(string: "https://github.com/andypduk/supergrok-zed")!
                )
                Link(
                    "License (MIT)",
                    destination: URL(string: "https://github.com/andypduk/supergrok-zed/blob/main/LICENSE")!
                )
            }

            Section("Credits") {
                Text("Author")
                    .foregroundStyle(.secondary)
                Text("Andy Dennis")
                Text("Local OpenAI-compatible proxy for Grok in Zed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
                Text("Copyright © 2026 Andy Dennis. Licensed under the MIT License.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 8, for: .scrollContent)
    }
}
