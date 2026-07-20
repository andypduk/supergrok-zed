import SwiftUI

@main
struct SuperGrokZedApp: App {
    @State private var store = ServiceStore()

    var body: some Scene {
        MenuBarExtra {
            PopoverView(store: store)
        } label: {
            Image(systemName: store.status.systemImage)
                .symbolRenderingMode(.monochrome)
                .accessibilityLabel("SuperGrok for Zed — \(store.status.title)")
        }
        .menuBarExtraStyle(.window)
    }
}
