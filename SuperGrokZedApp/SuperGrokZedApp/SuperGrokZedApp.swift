import SwiftUI

@main
struct SuperGrokZedApp: App {
    @State private var store: ServiceStore

    init() {
        let store = ServiceStore()
        store.startPolling()
        _store = State(initialValue: store)
    }

    var body: some Scene {
        MenuBarExtra {
            PopoverView(store: store)
                .onAppear {
                    store.setPopoverPolling(true)
                }
                .onDisappear {
                    store.setPopoverPolling(false)
                }
        } label: {
            Image(systemName: store.status.systemImage)
                .symbolRenderingMode(.monochrome)
                .accessibilityLabel("SuperGrok for Zed — \(store.status.title)")
        }
        .menuBarExtraStyle(.window)
    }
}
