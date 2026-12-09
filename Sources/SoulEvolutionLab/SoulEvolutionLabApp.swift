import AppKit
import SwiftUI

@main
struct SoulEvolutionLabApp: App {
    @StateObject private var store = LabStore()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("My Lab") {
            ContentView()
                .environmentObject(store)
                .preferredColorScheme(store.preferredScheme)
                .frame(minWidth: 1140, minHeight: 760)
                .onAppear {
                    NSApplication.shared.activate(ignoringOtherApps: true)
                    if let window = NSApplication.shared.windows.first {
                        window.titlebarAppearsTransparent = true
                        window.isMovableByWindowBackground = true
                    }
                    PermissionCenter.shared.install()
                    PermissionCenter.shared.switchToFull = { store.setWorkerPermissionMode(.full) }
                    TelegramBridge.shared.start(store: store)
                    store.refreshAll()
                    RegionCapture.applyWindowSizeIfAsked()
                    TweakCenter.shared.resumeIfNeeded()
                    TweakCenter.shared.runCaptureModeIfAsked()
                    TweakCenter.shared.runAutoTweakIfAsked()
                    TweakCenter.shared.runAutoApproveIfAsked()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Sửa My Lab") {
                // ⌥E is a dead key on macOS (it types ´), so a menu shortcut never sees it: the keys are read by
                // `TweakCenter.installKeyMonitor` from the physical key instead, and the menu only names them.
                Button("Chế độ sửa (chọn vùng)   ⌥E") { EditModeState.shared.toggle() }
                Button("Mở “Sửa My Lab”   ⌥⇧E") { TweakCenter.shared.showCenter = true }
            }
        }
    }
}
