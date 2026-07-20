import SwiftUI

@main
struct SuperGrokZedApp: App {
    @State private var store = AppServices.store

    init() {
        // Health polling + sleep/wake recovery so the connector comes back after power-save.
        AppServices.store.beginLifecycleObservers()
    }

    var body: some Scene {
        MenuBarExtra {
            PopoverView(store: store)
        } label: {
            Label {
                Text("SuperGrok for Zed")
            } icon: {
                Image(store.status.menuBarImageName)
                    .renderingMode(.template)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 18, height: 18)
            }
            .labelStyle(.iconOnly)
            .accessibilityLabel("SuperGrok for Zed — \(store.status.title)")
        }
        .menuBarExtraStyle(.window)
    }
}
