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
                .background(BrowserAutoOpen())
                .onAppear {
                    NSApplication.shared.activate(ignoringOtherApps: true)
                    if let window = NSApplication.shared.windows.first {
                        window.titlebarAppearsTransparent = true
                        window.isMovableByWindowBackground = true
                    }
                    PermissionCenter.shared.install()
                    PermissionCenter.shared.switchToFull = { store.setWorkerPermissionMode(.full) }
                    TelegramBridge.shared.start(store: store)
                    ProjectBrowserModel.shared.store = store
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
            CommandMenu("Xem giao diện") {
                OpenProjectBrowserButton()
            }
            CommandMenu("Sửa My Lab") {
                // ⌥E is a dead key on macOS (it types ´), so a menu shortcut never sees it: the keys are read by
                // `TweakCenter.installKeyMonitor` from the physical key instead, and the menu only names them.
                Button("Chế độ sửa (chọn vùng)   ⌥E") { EditModeState.shared.toggle() }
                Button("Mở “Sửa My Lab”   ⌥⇧E") { TweakCenter.shared.showCenter = true }
            }
        }

        // A project's preview in a phone or desktop frame; ⌥E there picks an element and makes it a point for a ticket.
        Window("Trình duyệt project", id: ProjectBrowserModel.windowId) {
            ProjectBrowserView()
                .environmentObject(store)
                .preferredColorScheme(store.preferredScheme)
        }
        .defaultSize(width: 1180, height: 940)
    }
}

/// For screenshots and trials: `SOUL_LAB_BROWSER=<project>` (optionally `:<itemId>`) opens the project browser at launch and
/// starts the preview of that tree. `SOUL_LAB_BROWSER_PICK="<css selector>|<request>"` then picks that element as ⌥E and a
/// click would, and writes the request as a point for the ticket shown.
struct BrowserAutoOpen: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Color.clear.frame(width: 0, height: 0).onAppear {
            guard let raw = ProcessInfo.processInfo.environment["SOUL_LAB_BROWSER"], !raw.isEmpty else { return }
            let parts = raw.split(separator: ":").map(String.init)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                ProjectBrowserModel.shared.open(projectId: parts[0], itemId: parts.count > 1 ? Int64(parts[1]) : nil)
                openWindow(id: ProjectBrowserModel.windowId)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { ProjectBrowserModel.shared.start() }
                if let pick = ProcessInfo.processInfo.environment["SOUL_LAB_BROWSER_PICK"], let bar = pick.firstIndex(of: "|") {
                    Self.trialPick(selector: String(pick[..<bar]), request: String(pick[pick.index(after: bar)...]))
                }
            }
        }
    }
}

extension BrowserAutoOpen {
    @MainActor
    static func trialPick(selector: String, request: String) {
        let model = ProjectBrowserModel.shared
        guard model.pageLoads > 0, let web = model.webView else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { trialPick(selector: selector, request: request) }
            return
        }
        let sel = selector.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            model.picking = true
            web.evaluateJavaScript("""
            (() => { const el = document.querySelector('\(sel)'); if (!el) return 'missing';
              window.__labPick.set(true); el.dispatchEvent(new MouseEvent('mousemove', { bubbles: true })); el.click(); return 'ok'; })()
            """) { result, _ in
                FileHandle.standardError.write(Data("[browser] trial pick: \(result ?? "nil")\n".utf8))
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    model.request = request
                    model.saveToTicket()
                    FileHandle.standardError.write(Data("[browser] trial note saved: \(model.banner ?? model.error ?? "?")\n".utf8))
                }
            }
        }
    }
}

/// Menu item that opens the project browser on the selected project.
struct OpenProjectBrowserButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Trình duyệt project (xem thử và ghi ý)") {
            ProjectBrowserModel.shared.open()
            openWindow(id: ProjectBrowserModel.windowId)
        }
        .keyboardShortcut("b", modifiers: [.command, .shift])
    }
}
