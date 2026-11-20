import AppKit
import SwiftUI

@main
struct SoulEvolutionLabApp: App {
    @StateObject private var store = LabStore()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("Soul Evolution Lab") {
            ContentView()
                .environmentObject(store)
                .preferredColorScheme(store.isDarkMode ? .dark : .light)
                .frame(minWidth: 1140, minHeight: 760)
                .onAppear {
                    NSApplication.shared.activate(ignoringOtherApps: true)
                    if let window = NSApplication.shared.windows.first {
                        window.titlebarAppearsTransparent = true
                        window.isMovableByWindowBackground = true
                    }
                    store.refreshAll()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}
