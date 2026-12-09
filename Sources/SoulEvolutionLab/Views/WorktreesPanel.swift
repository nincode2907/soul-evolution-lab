import SoulLabKit
import SwiftUI

/// Worktrees of the project: whether each is finished, its disk space, and what is left to decide. The model (top right) analyses
/// one and advises what to do («Xem tình trạng», no ticket), or finishes it («Làm tiếp», reported in its ticket). Deleting only
/// needs the owner's confirmation.
struct WorktreesPanel: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @State private var provider: WorkerProvider = .claude
    @State private var model = "claude-sonnet-5-5"
    @State private var effort: WorkerEffort = .medium
    @State private var openReports: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("WORKTREE (\(store.worktreeStates.count))")
                        .font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                    Text(summaryLine).font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
                    if !store.worktreeSizes.isEmpty {
                        let total = store.worktreeStates.compactMap { store.worktreeSizes[$0.path] }.reduce(0, +)
                        Text("Tổng dung lượng: \(WorktreeOps.sizeText(total))").font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Model xử lý worktree").font(.system(size: 10.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                    ModelPickerRow(provider: $provider, model: $model, effort: $effort, providerWidth: 92, modelWidth: 170, effortWidth: 92, remember: "worktree")
                }
            }
            if store.worktreeStates.isEmpty {
                Text("Đang đọc worktree…").font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
            ForEach(store.worktreeStates) { wt in row(wt) }
        }
        .onAppear {
            provider = store.defaultAIProvider
            model = store.defaultAIModel
            effort = store.defaultAIEffort
            store.reloadWorktrees()
        }
        .sheet(item: Binding(get: { store.pendingWorktreeDelete }, set: { if $0 == nil { store.pendingWorktreeDelete = nil } })) { wt in
            WorktreeDeleteSheet(state: wt, report: store.worktreeReports[wt.path])
                .environmentObject(store)
                .preferredColorScheme(store.preferredScheme)
        }
    }

    private var summaryLine: String {
        let s = store.worktreeStates.filter { !$0.isMain }
        let done = s.filter { $0.verdict == .doneClean }.count
        let dirty = s.filter { $0.verdict == .doneDirty }.count
        let open = s.filter { $0.verdict == .open }.count
        return "\(done) đã xong, xoá được · \(dirty) đã gộp nhưng còn file dở · \(open) chưa xong"
    }

    private func row(_ wt: WorktreeState) -> some View {
        let (label, color): (String, Color) = {
            switch wt.verdict {
            case .main: return ("Nhánh chính", LiquidPalette.accentBlue)
            case .doneClean: return ("Đã xong", LiquidPalette.accentEmerald)
            case .doneDirty: return ("Đã gộp · còn file dở", LiquidPalette.accentAmber)
            case .open: return ("Chưa xong", LiquidPalette.accentCoral)
            }
        }()
        let busy = store.worktreeBusy.contains(wt.path)
        let report = store.worktreeReports[wt.path]
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(wt.branch).font(.system(size: 13, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                        Text(label).font(.system(size: 10.5, weight: .bold)).padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Capsule().fill(color.opacity(0.18))).foregroundColor(color)
                        if !wt.isMain {
                            if wt.ahead > 0 { LiquidPill(text: "\(wt.ahead) commit chưa gộp", tint: LiquidPalette.accentCoral) }
                            if !wt.dirtyFiles.isEmpty { LiquidPill(text: "\(wt.dirtyFiles.count) file chưa commit", tint: LiquidPalette.accentAmber) }
                            LiquidPill(text: "sau main \(wt.behind)")
                        }
                        if let id = wt.itemId { LiquidPill(text: "ticket #\(id)", tint: LiquidPalette.accentBlue) }
                        LiquidPill(text: store.worktreeSizes[wt.path].map { WorktreeOps.sizeText($0) } ?? "đang đo dung lượng…", dotColor: LiquidPalette.textMuted(scheme))
                            .help("Dung lượng thư mục trên ổ đĩa")
                    }
                    Text(wt.advice).font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
                    Text("\(wt.path) · \(wt.lastCommitDate.map { WorktreeState.ageText($0) } ?? "?") · \(wt.lastCommitSubject)")
                        .font(.system(size: 10.5, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme)).lineLimit(1)
                }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                if !wt.isMain {
                    Button("Xem tình trạng") { store.reviewWorktree(wt, provider: provider, model: model, effort: provider == .agy ? nil : effort) }
                        .buttonStyle(LiquidGlassButtonStyle())
                        .disabled(busy || store.isStopped)
                        .help("\(provider.displayName) · \(model) đọc worktree (chỉ đọc), phân tích và khuyên nên làm gì")
                    Button("Làm tiếp") { store.continueWorktree(wt, provider: provider, model: model, effort: effort) }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                        .disabled(busy || store.isBusy || store.isStopped)
                        .help("\(provider.displayName) · \(model) tự đọc worktree, làm nốt phần dở rồi báo cáo trong ticket\(wt.itemId.map { " #\($0)" } ?? ""); xong thì review độc lập tự chạy")
                    Button {
                        store.pendingWorktreeDelete = wt
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(LiquidGlassButtonStyle(tint: LiquidPalette.accentCoral))
                    .disabled(busy)
                    .help("Xoá worktree (hỏi xác nhận trước)")
                }
                Button("VS Code") { GitInspector.openInVSCode(path: wt.path) }.buttonStyle(LiquidGlassButtonStyle())
                Button("Terminal") { GitInspector.openInTerminal(path: wt.path) }.buttonStyle(LiquidGlassButtonStyle())
            }
            if let report {
                HStack(spacing: 8) {
                    if let advice = report.advice {
                        Text(advice).font(.system(size: 12, weight: .bold)).foregroundColor(adviceColor(advice))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(adviceColor(advice).opacity(0.15)))
                    }
                    if report.costUSD > 0 || !report.at.isEmpty {
                        Text([report.at.isEmpty ? nil : StateTimelineView.timeText(report.at), report.costUSD > 0 ? report.costUSD.usdText : nil].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
                    }
                    Button(openReports.contains(wt.path) ? "Ẩn phân tích của \(report.model)" : "Xem phân tích của \(report.model)") {
                        if openReports.contains(wt.path) { openReports.remove(wt.path) } else { openReports.insert(wt.path) }
                    }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundColor(LiquidPalette.accentBlue).pointerCursor()
                }
                if openReports.contains(wt.path) {
                    MarkdownDocument(report.text, baseSize: 12.5)
                        .padding(10)
                        .liquidGlassCard(cornerRadius: 10)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 11)
        .onChange(of: report?.text) { _ in if report != nil { openReports.insert(wt.path) } }
    }

    private func adviceColor(_ advice: String) -> Color {
        let a = advice.lowercased()
        if a.contains("giữ lại") || a.contains("làm tiếp") { return LiquidPalette.accentBlue }
        if a.contains("gộp") { return LiquidPalette.accentEmerald }
        if a.contains("xoá") || a.contains("xóa") { return LiquidPalette.accentCoral }
        return LiquidPalette.accentAmber
    }

}

/// «Xoá» a worktree: the owner confirms. What is lost is stated from git; uncommitted files still need an explicit «bỏ».
struct WorktreeDeleteSheet: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    let state: WorktreeState
    let report: WorktreeReport?
    @State private var discardChanges = false
    @State private var deleteBranch = false

    var body: some View { sheetBody.tweakablePopup("worktree-delete", "Cả hộp xoá worktree") }


    @ViewBuilder private var sheetBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Xoá worktree \(state.branch)?").font(.system(size: 19, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme))
            Text(state.advice).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
            if let advice = report?.advice, let model = report?.model {
                Text("Lần phân tích gần nhất (\(model)): \(advice)")
                    .font(.system(size: 12, weight: .semibold)).foregroundColor(LiquidPalette.accentAmber)
            }
            if !state.dirtyFiles.isEmpty {
                Toggle(isOn: $discardChanges) {
                    Text("Bỏ \(state.dirtyFiles.count) file chưa commit (mất hẳn): \(state.dirtyFiles.prefix(6).joined(separator: ", "))\(state.dirtyFiles.count > 6 ? "…" : "")")
                        .font(.system(size: 12.5)).foregroundColor(LiquidPalette.accentCoral)
                }
                .toggleStyle(.checkbox)
            }
            Toggle(isOn: $deleteBranch) {
                Text(state.merged ? "Xoá cả nhánh \(state.branch) (đã gộp vào main, không mất commit)"
                                  : "Xoá cả nhánh \(state.branch): MẤT \(state.ahead) commit chưa gộp")
                    .font(.system(size: 12.5)).foregroundColor(state.merged ? LiquidPalette.textPrimary(scheme) : LiquidPalette.accentCoral)
            }
            .toggleStyle(.checkbox)
            HStack {
                Spacer()
                Button("Giữ lại") { store.pendingWorktreeDelete = nil }.buttonStyle(LiquidGlassButtonStyle())
                Button(deleteBranch ? "Xoá worktree và nhánh" : "Xoá worktree, giữ nhánh") {
                    store.deleteWorktree(state, discardChanges: discardChanges, deleteBranch: deleteBranch)
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentCoral))
                .disabled(!state.dirtyFiles.isEmpty && !discardChanges)
            }
        }
        .padding(22)
        .frame(width: 560)
        .onAppear { deleteBranch = state.merged }
    }
}
