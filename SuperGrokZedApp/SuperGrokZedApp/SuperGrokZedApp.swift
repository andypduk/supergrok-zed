import SwiftUI

@main
struct SuperGrokZedApp: App {
    @State private var store = AppServices.store

    init() {
        AppServices.store.startPolling()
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
