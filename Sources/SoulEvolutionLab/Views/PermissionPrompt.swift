import AppKit
import SoulLabKit
import SwiftUI

/// Questions from running workers («may I run `cargo check`?») shown one at a time in a floating panel, so they stay
/// on top of any open sheet and bring the app forward. Enter allows, ⌘Enter allows the same kind for the rest of the run,
/// Esc refuses. Unanswered questions are refused by `PermissionBroker` after its time limit.
@MainActor
final class PermissionCenter: ObservableObject {
    static let shared = PermissionCenter()

    @Published private(set) var pending: [PermissionRequest] = []
    private var panel: NSPanel?
    /// Saves the full mode (LabStore); set at launch.
    var switchToFull: (() -> Void)?
    /// Also shows each question elsewhere (Telegram) and takes it away when it is answered.
    var mirrors: [(show: (PermissionRequest) -> Void, dismiss: (UUID) -> Void)] = []

    /// Connects the broker to this window. Called once at launch.
    func install() {
        PermissionBroker.shared.presenter = { request in
            DispatchQueue.main.async { PermissionCenter.shared.show(request) }
        }
        PermissionBroker.shared.dismisser = { id in
            DispatchQueue.main.async { PermissionCenter.shared.remove(id) }
        }
    }

    var current: PermissionRequest? { pending.first }

    func answer(_ answer: PermissionAnswer) {
        guard let r = current else { return }
        PermissionBroker.shared.answer(r.id, answer)
        remove(r.id)
    }

    /// «Toàn quyền từ giờ»: saves full mode and allows every question now waiting; runs that are going on use it from
    /// their next question (the mode is read at each question).
    func allowAllFromNowOn() {
        switchToFull?()
        for r in pending { PermissionBroker.shared.answer(r.id, .allow) }
        for r in pending { remove(r.id) }
    }

    private func show(_ request: PermissionRequest) {
        pending.append(request)
        presentPanel()
        NSApp.requestUserAttention(.criticalRequest)
        for m in mirrors { m.show(request) }
    }

    private func remove(_ id: UUID) {
        guard pending.contains(where: { $0.id == id }) else { return }
        pending.removeAll { $0.id == id }
        for m in mirrors { m.dismiss(id) }
        if pending.isEmpty {
            panel?.orderOut(nil)
        }
    }

    private func presentPanel() {
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 320),
                            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            p.title = "AI xin quyền"
            p.titlebarAppearsTransparent = true
            p.isFloatingPanel = true
            p.level = .floating
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.becomesKeyOnlyIfNeeded = false
            // The panel follows the height of its content: a long command is shown whole, not cut to one line.
            let host = NSHostingController(rootView: PermissionPromptView().environmentObject(self))
            host.sizingOptions = [.preferredContentSize]
            p.contentViewController = host
            // Closing the panel with its red button refuses the question on screen.
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: p, queue: .main) { _ in
                MainActor.assumeIsolated {
                    let center = PermissionCenter.shared
                    if center.current != nil { center.answer(.deny("Sếp đóng hộp xin quyền: không cho phép.")) }
                }
            }
            panel = p
        }
        guard let panel else { return }
        if !panel.isVisible {
            if let main = NSApp.windows.first(where: { $0 !== panel && $0.isVisible }) {
                let f = main.frame
                panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.midY - panel.frame.height / 2))
            } else {
                panel.center()
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }
}

struct PermissionPromptView: View {
    @EnvironmentObject var center: PermissionCenter
    @State private var note = ""
    @FocusState private var noteFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let r = center.current {
                header(r)
                ScrollView(.vertical) {
                    Text(r.summary)
                        .font(.system(size: 12.5, design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(minHeight: 40, maxHeight: min(220, CGFloat(r.summary.count / 70 + 1) * 18 + 24))
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.07)))
                if !r.description.isEmpty {
                    Text(r.description).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                TextField("Hoặc bảo AI làm cách khác (Enter trong ô này = từ chối kèm lời nhắn)", text: $note)
                    .textFieldStyle(.roundedBorder)
                    .focused($noteFocused)
                    .onSubmit { deny() }
                buttons(r)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 30)
        .padding(.bottom, 16)
        .frame(width: 620)
        .onChange(of: center.current?.id) { _ in note = ""; noteFocused = false }
    }

    private func header(_ r: PermissionRequest) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("\(r.projectId) · #\(r.itemId) · \(r.role.rawValue) muốn dùng \(r.toolName)")
                .font(.system(size: 14, weight: .semibold))
            Spacer()
            if center.pending.count > 1 {
                Text("còn \(center.pending.count - 1) câu chờ").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    private func buttons(_ r: PermissionRequest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button("Từ chối (Esc)") { deny() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if !r.similarKey.isEmpty {
                    Button("Cho phép «\(r.similarKey)» tới hết lượt (⌘Enter)") { center.answer(.allowSimilar) }
                        .keyboardShortcut(.return, modifiers: .command)
                        .help("Các lệnh sau chỉ gồm những chương trình này sẽ tự chạy tới hết lượt; vẫn được ghi vào log quyền.")
                }
                Button("Cho phép (Enter)") { center.answer(.allow) }
                    .keyboardShortcut(.defaultAction)
            }
            HStack(spacing: 6) {
                if r.similarKey.isEmpty {
                    Text("Loại này lần nào cũng phải hỏi (chạy mã qua python/sh, có $( ), ngoặc, hoặc ghi file ngoài worktree).")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Toàn quyền từ giờ (có ghi log)") { center.allowAllFromNowOn() }
                    .buttonStyle(.link)
                    .font(.system(size: 11.5))
                    .help("Lưu chế độ «Toàn quyền, có ghi log» (đổi lại trong Cài đặt) và cho phép mọi câu đang chờ. Lượt đang chạy dùng ngay từ câu hỏi sau.")
            }
        }
    }

    private func deny() {
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        center.answer(.deny(text.isEmpty ? "Sếp không cho phép lệnh này." : "Sếp không cho phép lệnh này và nhắn: \(text)"))
    }
}
