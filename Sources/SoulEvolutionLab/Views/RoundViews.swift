import SoulLabKit
import SwiftUI

// MARK: - Shared bits

private func statusColor(_ s: GateStatus) -> Color {
    switch s {
    case .pass, .waived: return LiquidPalette.accentEmerald
    case .fail: return LiquidPalette.accentCoral
    case .pending, .needsDecision: return LiquidPalette.accentAmber
    case .off: return LiquidPalette.accentBlue.opacity(0.5)
    }
}

private func statusIcon(_ s: GateStatus) -> String {
    switch s {
    case .pass: return "checkmark.circle.fill"
    case .waived: return "checkmark.seal"
    case .fail: return "xmark.octagon.fill"
    case .pending: return "clock.fill"
    case .needsDecision: return "questionmark.diamond.fill"
    case .off: return "circle.dashed"
    }
}

private func statusLabel(_ s: GateStatus) -> String {
    switch s {
    case .pass: return "xanh"
    case .waived: return "sếp chấp nhận"
    case .fail: return "trượt"
    case .pending: return "chưa đủ bằng chứng"
    case .needsDecision: return "cần sếp quyết"
    case .off: return "tắt"
    }
}

private struct SectionTitle: View {
    @Environment(\.colorScheme) private var scheme
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        Text(text).font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
    }
}

// MARK: - Gates: decision first, details behind a disclosure

struct GatePanel: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @ObservedObject var round: RoundStore
    let item: ImprovementItem
    @State private var open = false
    @State private var waiveCheck: GateCheck?
    @State private var waiveReason = ""
    @State private var showPaste = false
    @State private var pasteText = ""
    @State private var showClaim = false
    @State private var claimText = ""

    var body: some View {
        let report = round.gates[item.id]
        let blocking = report?.checks.filter { $0.isBlocking } ?? []
        let guardsOn = report?.checks.filter { $0.isGuard && $0.status != .off }.count ?? 0
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                SectionTitle("CỬA MERGE")
                if let report {
                    LiquidPill(
                        text: report.canMerge ? "Merge mở: mọi cửa xanh" : "Merge khoá: \(blocking.count) cửa chưa xanh",
                        dotColor: report.canMerge ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral,
                        tint: report.canMerge ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral, filled: true
                    )
                    if guardsOn > 0 { LiquidPill(text: "\(guardsOn) khóa tùy chọn đang bật", tint: LiquidPalette.accentBlue) }
                } else {
                    LiquidPill(text: "Đang tính…", tint: LiquidPalette.accentAmber)
                }
                if let behind = round.behindMain[item.id], behind > 0 {
                    LiquidPill(text: "main đã đi tiếp \(behind) commit", tint: LiquidPalette.accentAmber, filled: true)
                }
                Spacer()
                Button(open ? "Ẩn chi tiết" : "Chi tiết từng cửa") { withAnimation(.easeInOut(duration: 0.18)) { open.toggle() } }
                    .buttonStyle(LiquidGlassButtonStyle())
            }
            if !open, let first = blocking.first {
                Text("Việc trước mắt: \(first.title) — \(first.detail)").font(.system(size: 12.5)).foregroundColor(LiquidPalette.accentAmber).lineLimit(2)
            }
            if open, let report {
                VStack(spacing: 6) {
                    ForEach(report.checks) { c in checkRow(c) }
                }
                .transition(.opacity)
                evidenceActions
            }
            if round.running {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(round.progressText).font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 12)
        .sheet(item: $waiveCheck) { c in waiveSheet(c).tweakablePopup("waive-check", "Cả hộp miễn cửa kiểm").preferredColorScheme(store.preferredScheme) }
        .sheet(isPresented: $showPaste) { pasteSheet(title: "Dán kết quả \(store.selectedProject.map { RoundConfig.testLabel(project: $0, command: store.engine.roundConfig(for: $0).testCommand) } ?? "test")", text: $pasteText, action: "Ghi kết quả test") {
            if let p = store.selectedProject { round.pasteTestOutput(project: p, item: item, text: pasteText) }
            pasteText = ""
        }.tweakablePopup("paste-test", "Cả hộp dán kết quả test").preferredColorScheme(store.preferredScheme) }
        .sheet(isPresented: $showClaim) { pasteSheet(title: "Lời khai của agent về kết quả của nó", text: $claimText, action: "Ghi lời khai (không phải số đo)") {
            if let p = store.selectedProject { round.agentClaim(project: p, item: item, text: claimText, by: "agent") }
            claimText = ""
        }.tweakablePopup("paste-claim", "Cả hộp lời khai agent").preferredColorScheme(store.preferredScheme) }
    }

    private func checkRow(_ c: GateCheck) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: statusIcon(c.status)).foregroundColor(statusColor(c.status)).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(c.title).font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                    Text(statusLabel(c.status)).font(.system(size: 11)).foregroundColor(statusColor(c.status))
                    if !c.blocksMerge { Text("sau khi gộp").font(.system(size: 10.5)).foregroundColor(LiquidPalette.textMuted(scheme)) }
                    if c.isGuard { Text("tùy chọn").font(.system(size: 10.5)).foregroundColor(LiquidPalette.textMuted(scheme)) }
                }
                Text(c.detail).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme)).textSelection(.enabled)
                if let w = c.waiverReason { Text("Lý do sếp chấp nhận: \(w)").font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentEmerald) }
            }
            Spacer()
            if c.isWaivable && c.blocksMerge {
                Button("Chấp nhận kèm lý do") { waiveCheck = c }.buttonStyle(LiquidGlassButtonStyle())
            }
        }
        .padding(.vertical, 3)
    }

    private var evidenceActions: some View {
        HStack(spacing: 8) {
            if let p = store.selectedProject {
                Button("Chạy test worktree") { round.runTests(project: p, item: item) }
                    .disabled(round.running || store.isStopped)
                Button("Dán kết quả test") { showPaste = true }
                Button("Đếm khóa trần regex") { round.recordRatchet(project: p, item: item) }.disabled(round.running)
                if (round.behindMain[item.id] ?? 0) > 0 {
                    Button("Kéo main vào worktree") { round.syncWithMain(project: p, item: item) }.disabled(round.running)
                }
                Button("Ghi lời khai agent") { showClaim = true }
                Button("Xuất văn bản") { round.prepareExport(project: p, item: item) }
            }
            Spacer()
        }
        .buttonStyle(LiquidGlassButtonStyle())
    }

    private func waiveSheet(_ c: GateCheck) -> some View {
        ZStack {
            LiquidCanvasBackground()
            VStack(alignment: .leading, spacing: 12) {
                Text("Chấp nhận “\(c.title)” chưa xanh").font(.system(size: 18, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                Text(c.detail).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                Text("Lý do được lưu cùng mục và hiện trong lead log. Cửa đã trượt thì không chấp nhận được; chỉ cửa thiếu bằng chứng hay mơ hồ.")
                    .font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme))
                TextEditor(text: $waiveReason).frame(minHeight: 90).scrollContentBackground(.hidden).padding(8).liquidGlassCard(cornerRadius: 10)
                HStack {
                    Spacer()
                    Button("Huỷ") { waiveCheck = nil }.buttonStyle(LiquidGlassButtonStyle())
                    Button("Chấp nhận") {
                        if let p = store.selectedProject { round.waive(project: p, item: item, checkId: c.id, reason: waiveReason) }
                        waiveReason = ""
                        waiveCheck = nil
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentAmber))
                    .disabled(waiveReason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(22)
        }
        .frame(width: 520, height: 330)
    }

    private func pasteSheet(title: String, text: Binding<String>, action: String, onDone: @escaping () -> Void) -> some View {
        ZStack {
            LiquidCanvasBackground()
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.system(size: 18, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                TextEditor(text: text).font(.system(size: 11.5, design: .monospaced)).frame(minHeight: 200).scrollContentBackground(.hidden).padding(8).liquidGlassCard(cornerRadius: 10)
                HStack {
                    Spacer()
                    Button("Huỷ") { showPaste = false; showClaim = false }.buttonStyle(LiquidGlassButtonStyle())
                    Button(action) { onDone(); showPaste = false; showClaim = false }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                        .disabled(text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(22)
        }
        .frame(width: 600, height: 380)
    }
}

// MARK: - Measurement: pick suites, see the plan, confirm

struct MeasurePanel: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @ObservedObject var round: RoundStore
    let item: ImprovementItem
    @State private var selected: Set<String> = []
    @State private var repeats = 1
    @State private var allowUnknown = false
    @State private var open = false
    @State private var didInit = false

    private var project: Project? { store.selectedProject }

    var body: some View {
        let meta = round.ledger().planMeta(itemId: item.id)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                SectionTitle("ĐO BẰNG MODEL THẬT (SẾP XÁC NHẬN TỪNG LẦN)")
                if let meta, !meta.ownSuites.isEmpty { LiquidPill(text: "Bộ riêng: \(meta.ownSuites.joined(separator: ", "))", tint: LiquidPalette.accentBlue) }
                Spacer()
                Button(open ? "Thu gọn" : "Chọn bộ đo") { withAnimation(.easeInOut(duration: 0.18)) { open.toggle() } }.buttonStyle(LiquidGlassButtonStyle())
            }
            if open {
                VStack(spacing: 4) {
                    ForEach(round.suites) { s in suiteRow(s, ownSuites: meta?.ownSuites ?? []) }
                    if round.suites.isEmpty { Text("Chưa thấy bộ đo nào trong eval/ của dự án.").font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme)) }
                }
                HStack(spacing: 10) {
                    Stepper("Lặp \(repeats) lượt", value: $repeats, in: 1...3).font(.system(size: 12))
                    Button("Chọn bộ hồi quy") { selectRegression() }
                    Button("Bỏ chọn") { selected = [] }
                    Spacer()
                }
                .buttonStyle(LiquidGlassButtonStyle())
            }
            HStack(spacing: 8) {
                Button("Đo Trước (main)") { prepare("before") }
                    .buttonStyle(LiquidGlassButtonStyle())
                Button("Đo Sau (worktree)") { prepare("after") }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                    .disabled(item.worktreePath == nil)
                if item.state == .merged {
                    Button("Lead đo lại trên main") { prepare("lead") }.buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                }
                Text("Bấm chỉ mở bảng kế hoạch; chưa tốn lần gọi nào.").font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                Spacer()
            }
            .disabled(round.running || store.isStopped || selected.isEmpty)
            if round.running {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(round.progressText).font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 12)
        .onAppear { initSelection(meta: meta) }
        .sheet(item: Binding(get: { round.pending }, set: { if $0 == nil { round.cancelPending() } })) { p in
            MeasurementConfirmSheet(round: round, pending: p, allowUnknown: $allowUnknown, replan: { prepare(p.plan.phase) })
                .environmentObject(store)
                .preferredColorScheme(store.preferredScheme)
        }
    }

    private func initSelection(meta: PlanMeta?) {
        guard !didInit else { return }
        didInit = true
        selectRegression()
        for s in meta?.ownSuites ?? [] { selected.insert(s) }
    }

    private func selectRegression() {
        guard let p = project else { return }
        for s in round.config(project: p).regressionSuites where round.suite(s) != nil { selected.insert(s) }
    }

    private func suiteRow(_ s: SuiteInfo, ownSuites: [String]) -> some View {
        Toggle(isOn: Binding(get: { selected.contains(s.id) }, set: { on in if on { selected.insert(s.id) } else { selected.remove(s.id) } })) {
            HStack(spacing: 8) {
                Text(s.id).font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundColor(LiquidPalette.textPrimary(scheme))
                Text("\(s.taskCount) ca").font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                LiquidPill(text: s.statusLabel, tint: s.isProposed ? LiquidPalette.accentAmber : LiquidPalette.accentEmerald)
                if ownSuites.contains(s.id) { LiquidPill(text: "bộ riêng", tint: LiquidPalette.accentBlue, filled: true) }
                Button(ownSuites.contains(s.id) ? "bỏ “bộ riêng”" : "đặt làm “bộ riêng”") {
                    if let p = project { round.setOwnSuite(project: p, item: item, suiteId: s.id, on: !ownSuites.contains(s.id)) }
                }
                .buttonStyle(.plain).font(.system(size: 11)).foregroundColor(LiquidPalette.accentBlue)
                if let cost = round.costLines[s.id] { Text(cost).font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme)) }
                if !s.criteriaChanges.isEmpty { Text("\(s.criteriaChanges.count) lần đổi tiêu chí").font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme)) }
                Spacer()
            }
        }
        .toggleStyle(.checkbox)
    }

    private func prepare(_ phase: String) {
        guard let p = project else { return }
        let reqs = selected.sorted().map { SuiteRequest(suiteId: $0, taskIds: nil, repeatCount: repeats) }
        round.prepare(project: p, item: item, phase: phase, requests: reqs, allowUnknownOwner: allowUnknown)
    }
}

struct MeasurementConfirmSheet: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @ObservedObject var round: RoundStore
    let pending: PendingMeasurement
    @Binding var allowUnknown: Bool
    let replan: () -> Void
    @State private var showCommands = false
    @State private var summarize = true
    @State private var sumProvider: WorkerProvider = .claude
    @State private var sumModel = "claude-sonnet-5-5"
    @State private var sumEffort: WorkerEffort = .medium

    var body: some View { sheetBody.tweakablePopup("measurement-confirm", "Cả hộp xác nhận đo") }


    @ViewBuilder private var sheetBody: some View {
        let plan = pending.plan
        let canStart: Bool = {
            if case .unknown = pending.ownerActivity ?? .idle(sinceSeconds: nil) { return plan.allowUnknownOwnerActivity }
            return true
        }()
        ZStack {
            LiquidCanvasBackground()
            VStack(alignment: .leading, spacing: 12) {
                Text("Xác nhận đo — tốn lần gọi model thật").font(.system(size: 20, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                Text("Mục #\(pending.item.id) · \(plan.phase == "before" ? "TRƯỚC trên main" : (plan.phase == "after" ? "SAU trên worktree" : "LEAD đo lại trên main")) · mã \(plan.commit)")
                    .font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                Text("Soul trả lời bằng: \(plan.soulModel ?? "model trong .env của dự án")")
                    .font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.accentBlue)

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(pending.requests, id: \.suiteId) { r in
                        let chunks = plan.chunks.filter { $0.suiteId == r.suiteId }
                        HStack {
                            Text(r.suiteId).font(.system(size: 12, weight: .semibold, design: .monospaced))
                            Spacer()
                            Text("\(chunks.reduce(0) { $0 + $1.taskIds.count }) ca × \(r.repeatCount) lượt · \(chunks.count) lần chạy · ~\(chunks.reduce(0) { $0 + $1.estimatedCalls }) lần gọi")
                                .font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        }
                    }
                }
                .padding(12).liquidGlassCard(cornerRadius: 12)

                HStack(spacing: 8) {
                    LiquidPill(text: "Ước lượng \(plan.estimatedCalls) lần gọi", tint: LiquidPalette.accentBlue, filled: true)
                    LiquidPill(text: pending.spend.message, tint: LiquidPalette.accentEmerald)
                }
                Text("Ước lượng dựa trên số lần gọi đã lưu của bộ đó khi có, nếu không là con số đoán. Không có trần: theo dõi chi phí trên thanh trên cùng và bấm “Tạm dừng vòng” khi muốn dừng.")
                    .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))

                ownerBlock

                VStack(alignment: .leading, spacing: 6) {
                    Toggle(isOn: $summarize) {
                        Text("AI tổng kết sau khi đo: đo có đúng không, so với ngưỡng và lần trước, vì sao trượt, làm gì tiếp")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .toggleStyle(.checkbox)
                    if summarize {
                        ModelPickerRow(provider: $sumProvider, model: $sumModel, effort: $sumEffort, providerWidth: 96, modelWidth: 200, effortWidth: 96, remember: "round.summary")
                    }
                }
                .padding(10)
                .liquidGlassCard(cornerRadius: 10)

                DisclosureGroup(isExpanded: $showCommands) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(pending.commands, id: \.self) { c in Text(c).font(.system(size: 10.5, design: .monospaced)).textSelection(.enabled).foregroundColor(LiquidPalette.textSecondary(scheme)) }
                    }
                } label: { Text("Lệnh sẽ chạy (\(pending.commands.count))").font(.system(size: 12.5, weight: .medium)) }

                HStack {
                    Spacer()
                    Button("Không đo") { round.cancelPending() }.buttonStyle(LiquidGlassButtonStyle())
                    Button("Xác nhận và đo") {
                        round.summaryChoice = summarize ? (sumProvider, sumModel, sumProvider == .agy ? nil : sumEffort) : nil
                        if let p = store.selectedProject { round.confirmAndRun(project: p) }
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                    .disabled(!canStart)
                }
            }
            .padding(24)
        }
        .frame(width: 680)
        .frame(minHeight: 540)
        .onAppear {
            sumProvider = store.defaultAIProvider
            sumModel = store.defaultAIModel
            sumEffort = store.defaultAIEffort
        }
    }

    @ViewBuilder
    private var ownerBlock: some View {
        switch pending.ownerActivity ?? .idle(sinceSeconds: nil) {
        case .idle(let since):
            Label("Sếp yên \(since.map { "\($0 / 60) phút" } ?? "từ lâu"): có thể chạy ngay (sau khi hết hàng đợi của máy).", systemImage: "moon.zzz.fill")
                .font(.system(size: 12.5)).foregroundColor(LiquidPalette.accentEmerald)
        case .busy(let wait):
            Label("Sếp vừa chat. Lab sẽ chờ thêm khoảng \(max(1, wait / 60)) phút rồi mới chạy từng lần; giữa các lần chạy nó kiểm tra lại.", systemImage: "bubble.left.and.text.bubble.right.fill")
                .font(.system(size: 12.5)).foregroundColor(LiquidPalette.accentAmber)
        case .unknown(let reason):
            VStack(alignment: .leading, spacing: 6) {
                Label("Không đọc được lượt chat gần nhất của sếp: \(reason)", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12.5)).foregroundColor(LiquidPalette.accentCoral)
                Toggle("Sếp xác nhận lúc này sếp không chat với Soul (lab không tự kiểm được)", isOn: Binding(get: { pending.plan.allowUnknownOwnerActivity }, set: { allowUnknown = $0; replan() }))
                    .font(.system(size: 12.5))
            }
        }
    }
}

// MARK: - Review findings

struct FindingsPanel: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @ObservedObject var round: RoundStore
    let item: ImprovementItem
    let latestReviewId: Int64?
    /// To name the earlier point a finding carries over («nối tiếp ý 3 vòng 1»).
    var reviews: [ReviewRecord] = []
    @State private var rejecting: ReviewFinding?
    @State private var reason = ""
    @State private var expanded: Set<String> = []

    var body: some View {
        let all = round.findings(item: item).filter { latestReviewId == nil || $0.reviewId == latestReviewId }
        if all.isEmpty {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 8) {
                let open = all.filter { $0.disposition == .open }.count
                HStack(spacing: 8) {
                    SectionTitle("PHÁT HIỆN CỦA REVIEW (\(all.count))")
                    LiquidPill(text: open == 0 ? "Đã xử lý hết" : "\(open) chưa xử lý", tint: open == 0 ? LiquidPalette.accentEmerald : LiquidPalette.accentAmber, filled: true)
                    Spacer()
                }
                ForEach(all) { f in findingRow(f) }
            }
            .sheet(item: $rejecting) { f in rejectSheet(f).tweakablePopup("reject-finding", "Cả hộp bác ý review").preferredColorScheme(store.preferredScheme) }
        }
    }

    private func color(_ s: ReviewFinding.Severity) -> Color {
        switch s {
        case .major: return LiquidPalette.accentCoral
        case .medium: return LiquidPalette.accentAmber
        default: return LiquidPalette.accentBlue
        }
    }

    private func findingRow(_ f: ReviewFinding) -> some View {
        let isOpen = expanded.contains(f.id)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                LiquidPill(text: f.severity.rawValue, tint: color(f.severity), filled: true)
                if !f.location.isEmpty { Text(f.location).font(.system(size: 11.5, design: .monospaced)).foregroundColor(LiquidPalette.textSecondary(scheme)) }
                Spacer()
                switch f.disposition {
                case .open:
                    Button("Đã sửa") { act(f, .fixed, "") }
                    Button("Bác (ghi lý do)") { rejecting = f }
                case .fixed:
                    LiquidPill(text: "đã sửa", tint: LiquidPalette.accentEmerald)
                    Button("Mở lại") { act(f, .open, "") }
                case .rejected:
                    LiquidPill(text: "đã bác", tint: LiquidPalette.accentAmber)
                    Button("Mở lại") { act(f, .open, "") }
                }
            }
            .buttonStyle(LiquidGlassButtonStyle())
            MarkdownText(f.headline)
                .font(.system(size: 13, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if !f.continues.isEmpty {
                let parts = f.continues.split(separator: "#")
                let sub = parts.first.flatMap { Int64($0) }.flatMap { rid in reviews.first { $0.id == rid }?.subRound }
                Text("Nối tiếp ý \(parts.count == 2 ? String(parts[1]) : f.continues)\(sub.map { " vòng \($0 + 1)" } ?? "") (sửa chưa xong)")
                    .font(.system(size: 11.5, weight: .semibold)).foregroundColor(LiquidPalette.accentAmber)
            }
            if f.outOfScope { Text("Ngoài phạm vi ticket: nên tách ticket riêng").font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme)) }
            if f.skippable { Text("Người review: có thể bỏ qua").font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme)) }
            MarkdownText(f.displayText)
                .font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme)).textSelection(.enabled)
                .lineLimit(isOpen ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
            if f.displayText.count >= 220 {
                Button(isOpen ? "Thu gọn" : "Xem đủ") { withAnimation(.easeInOut(duration: 0.15)) { if isOpen { expanded.remove(f.id) } else { expanded.insert(f.id) } } }
                    .buttonStyle(.plain).font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentBlue)
            }
            if f.disposition == .rejected { Text("Lý do bác: \(f.reason)").font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentAmber) }
        }
        .padding(10)
        .liquidGlassCard(cornerRadius: 10)
    }

    private func act(_ f: ReviewFinding, _ d: ReviewFinding.Disposition, _ why: String) {
        if let p = store.selectedProject { round.disposition(project: p, item: item, findingId: f.id, d, reason: why) }
    }

    private func rejectSheet(_ f: ReviewFinding) -> some View {
        ZStack {
            LiquidCanvasBackground()
            VStack(alignment: .leading, spacing: 12) {
                Text("Bác phát hiện \(f.location.isEmpty ? "#\(f.index)" : f.location)").font(.system(size: 18, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                TextEditor(text: $reason).frame(minHeight: 100).scrollContentBackground(.hidden).padding(8).liquidGlassCard(cornerRadius: 10)
                HStack {
                    Spacer()
                    Button("Huỷ") { rejecting = nil }.buttonStyle(LiquidGlassButtonStyle())
                    Button("Bác") { act(f, .rejected, reason); reason = ""; rejecting = nil }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentAmber))
                        .disabled(reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(22)
        }
        .frame(width: 520, height: 300)
    }
}

// MARK: - Exports

struct ExportSheet: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var round: RoundStore
    let bundle: ExportBundle
    let title: String
    @State private var tab = 0

    private var texts: [(String, String)] {
        [
            ("Dòng quyết định", bundle.decisionLine),
            ("levels.md", bundle.levelNotes.isEmpty ? "(Không có cửa nào của levels.md gắn với bộ đã đo.)" : bundle.levelNotes.joined(separator: "\n\n")),
            ("state.md", bundle.stateMarkdown),
            ("Lead log", bundle.leadLogEntry),
            ("Commit Merge", bundle.commitMessage),
        ]
    }

    var body: some View { sheetBody.tweakablePopup("export", "Cả hộp xuất gói") }


    @ViewBuilder private var sheetBody: some View {
        ZStack {
            LiquidCanvasBackground()
            VStack(alignment: .leading, spacing: 12) {
                Text("Xuất văn bản: \(title)").font(.system(size: 19, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                Text("Lab chỉ soạn chữ từ bằng chứng đã ghi; sếp hoặc lead dán vào soul-core (Q23). Chỗ nào ghi THIẾU là bằng chứng chưa có, lab không điền thay.")
                    .font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
                if !bundle.missing.isEmpty {
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 3) { ForEach(bundle.missing, id: \.self) { Text("• \($0)").font(.system(size: 12)) } }
                            .foregroundColor(LiquidPalette.accentAmber)
                    } label: { Text("\(bundle.missing.count) mục bằng chứng còn thiếu").font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.accentAmber) }
                }
                Picker("", selection: $tab) {
                    ForEach(Array(texts.enumerated()), id: \.offset) { i, t in Text(t.0).tag(i) }
                }
                .pickerStyle(.segmented).labelsHidden()
                ScrollView {
                    Text(texts[tab].1).font(.system(size: 11.5, design: .monospaced)).foregroundColor(LiquidPalette.textPrimary(scheme))
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
                .liquidGlassCard(cornerRadius: 10)
                HStack {
                    Button("Sao chép") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(texts[tab].1, forType: .string)
                    }.buttonStyle(LiquidGlassButtonStyle(prominent: true))
                    if let w = RoundExports.stateLineWarning(bundle.stateMarkdown), tab == 2 { Text(w).font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentAmber) }
                    Spacer()
                    Button("Đóng") { round.exportBundle = nil }.buttonStyle(LiquidGlassButtonStyle())
                }
            }
            .padding(22)
        }
        .frame(width: 720, height: 560)
    }
}

// MARK: - Several items at once

struct BatchSheet: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @ObservedObject var round: RoundStore
    let plan: BatchPlan
    @State private var approved: Set<Int64> = []
    @State private var primed = false

    var body: some View { sheetBody.tweakablePopup("batch", "Cả hộp chạy loạt") }


    @ViewBuilder private var sheetBody: some View {
        ZStack {
            LiquidCanvasBackground()
            VStack(alignment: .leading, spacing: 12) {
                Text("Kế hoạch \(plan.rows.count) mục: sếp duyệt trước, rồi mới tốn lần gọi").font(.system(size: 19, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                HStack(spacing: 8) {
                    LiquidPill(text: "Ước tính ~\(plan.totalCalls) lần gọi đo", tint: LiquidPalette.accentBlue, filled: true)
                    LiquidPill(text: "Gộp theo thứ tự: " + plan.mergeOrder.map { "#\($0)" }.joined(separator: " → "), tint: LiquidPalette.accentEmerald)
                }
                ScrollView {
                    VStack(spacing: 8) { ForEach(plan.rows) { row in rowView(row) } }
                }
                ForEach(plan.warnings, id: \.self) { Text("⚠︎ \($0)").font(.system(size: 12)).foregroundColor(LiquidPalette.accentAmber) }
                HStack {
                    Button("Không duyệt mục nào") { if let p = store.selectedProject { round.approveBatch(project: p, approved: []) } }.buttonStyle(LiquidGlassButtonStyle())
                    Spacer()
                    Button("Duyệt tất cả") { if let p = store.selectedProject { round.approveBatch(project: p, approved: Set(plan.rows.map(\.spec.itemId))) } }.buttonStyle(LiquidGlassButtonStyle())
                    Button("Duyệt \(approved.count) mục đã chọn") { if let p = store.selectedProject { round.approveBatch(project: p, approved: approved) } }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                        .disabled(approved.isEmpty)
                }
            }
            .padding(22)
        }
        .frame(width: 760, height: 560)
        .onAppear { if !primed { primed = true } }
    }

    private func rowView(_ row: BatchRow) -> some View {
        let s = row.spec
        return HStack(alignment: .top, spacing: 10) {
            Toggle("", isOn: Binding(get: { approved.contains(s.itemId) }, set: { on in if on { approved.insert(s.itemId) } else { approved.remove(s.itemId) } })).toggleStyle(.checkbox).labelsHidden()
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("#\(s.itemId) · \(s.title)").font(.system(size: 13, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                    LiquidPill(text: s.kind.label, tint: LiquidPalette.accentBlue)
                    LiquidPill(text: "~\(s.estimatedCalls) lần gọi", tint: LiquidPalette.accentBlue)
                    LiquidPill(text: "gộp thứ \(row.mergeOrder)", tint: LiquidPalette.accentEmerald)
                    LiquidPill(text: "xung đột: \(row.worstConflict.label)", tint: row.worstConflict >= .medium ? LiquidPalette.accentCoral : LiquidPalette.accentEmerald)
                }
                Text(s.task.isEmpty ? "(chưa có mô tả)" : String(s.task.prefix(180))).font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("File dự kiến: " + (s.expectedFiles.isEmpty ? "chưa khai" : s.expectedFiles.joined(separator: ", "))).font(.system(size: 11.5, design: .monospaced))
                        if !row.hotFiles.isEmpty { Text("File dùng chung: \(row.hotFiles.joined(separator: ", "))").font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentCoral) }
                        ForEach(row.conflicts, id: \.with) { c in Text("với #\(c.with): \(c.level.label) (\(c.files.joined(separator: ", ")))").font(.system(size: 11.5)) }
                        if !row.remeasureAfter.isEmpty { Text("Đo lại sau khi gộp: " + row.remeasureAfter.map { "#\($0)" }.joined(separator: ", ")).font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentAmber) }
                    }.foregroundColor(LiquidPalette.textSecondary(scheme))
                } label: { Text("Chi tiết").font(.system(size: 11.5)) }
            }
            Spacer()
        }
        .padding(10)
        .liquidGlassCard(cornerRadius: 12)
    }
}

// MARK: - Level gates: threshold, evidence, what moves it

struct LevelGatesView: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    let level: Int
    @State private var pasteFor: LevelGateRow?
    @State private var pasteText = ""

    var body: some View {
        let md = store.evolution?.levelsMarkdown ?? ""
        let rows = LevelTracking.parseGates(levelsMarkdown: md).filter { $0.level == level || $0.level == level + 1 }
        let evidence = LevelEvidenceStore(db: store.db)
        VStack(alignment: .leading, spacing: 10) {
            Text("CỬA CỦA CẤP \(level) VÀ CẤP \(level + 1): NGƯỠNG · BẰNG CHỨNG · CÁI GÌ LÀM NÓ TIẾN").font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
            Text(LevelTracking.moverSummary(rows.filter { $0.level == level + 1 })).font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("Cấp \(row.level) · \(row.name)").font(.system(size: 13, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                        if let s = row.score, let m = row.maxScore { LiquidPill(text: "điểm \(s)/\(m)", tint: LiquidPalette.accentBlue) }
                        ForEach(row.drivers, id: \.self) { d in LiquidPill(text: d.label, tint: LiquidPalette.accentAmber, filled: true) }
                        Spacer()
                    }
                    MarkdownText("Ngưỡng: \(row.threshold)").font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 5) {
                            MarkdownText("Hiện có (levels.md): \(row.current)").font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme)).textSelection(.enabled)
                            Text("“Cái gì làm nó tiến” là cách lab đọc chữ trong ngưỡng, không phải số liệu của levels.md.").font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
                            if let cmd = row.evidenceCommand {
                                Text("Lệnh bằng chứng: \(cmd)").font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme)).textSelection(.enabled)
                                if let stored = store.selectedProject.flatMap({ evidence.latest(projectId: $0.id, command: cmd) }) {
                                    let rel = ReliabilityEvidence.parse(stored.output)
                                    Text("Kết quả đã lưu \(String(stored.recordedAt.prefix(10))): \(rel?.summary ?? String(stored.output.prefix(200)))").font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentEmerald)
                                } else if cmd.hasPrefix("docker compose exec") || cmd.hasPrefix("đếm") {
                                    Text("Chưa có kết quả lưu. Sếp chạy lệnh rồi dán kết quả vào đây.").font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentAmber)
                                }
                                if cmd.hasPrefix("docker compose exec") || cmd.hasPrefix("đếm") {
                                    Button("Dán kết quả lệnh") { pasteFor = row }.buttonStyle(LiquidGlassButtonStyle())
                                }
                            }
                        }
                    } label: { Text("Bằng chứng").font(.system(size: 12)) }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .liquidGlassCard(cornerRadius: 12)
            }
        }
        .sheet(item: $pasteFor) { row in
            ZStack {
                LiquidCanvasBackground()
                VStack(alignment: .leading, spacing: 12) {
                    Text("Kết quả lệnh cho cửa “\(row.name)”").font(.system(size: 18, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                    Text(row.evidenceCommand ?? "").font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
                    TextEditor(text: $pasteText).font(.system(size: 11.5, design: .monospaced)).frame(minHeight: 180).scrollContentBackground(.hidden).padding(8).liquidGlassCard(cornerRadius: 10)
                    HStack {
                        Spacer()
                        Button("Huỷ") { pasteFor = nil }.buttonStyle(LiquidGlassButtonStyle())
                        Button("Lưu") {
                            if let p = store.selectedProject, let cmd = row.evidenceCommand { try? evidence.save(projectId: p.id, command: cmd, output: pasteText) }
                            pasteText = ""
                            pasteFor = nil
                        }.buttonStyle(LiquidGlassButtonStyle(prominent: true)).disabled(pasteText.isEmpty)
                    }
                }
                .padding(22)
            }
            .frame(width: 600, height: 380)
            .tweakablePopup("paste-gate", "Cả hộp dán kết quả cửa kiểm")
            .preferredColorScheme(store.preferredScheme)
        }
    }
}

// Sheets need Identifiable items; the plan and the bundle are plain values.
struct BatchBox: Identifiable {
    let plan: BatchPlan
    var id: String { plan.mergeOrder.map(String.init).joined(separator: ",") }
}

struct ExportBox: Identifiable {
    let bundle: ExportBundle
    var id: String { bundle.commitMessage + bundle.leadLogEntry }
}
