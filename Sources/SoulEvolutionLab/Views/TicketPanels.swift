import SoulLabKit
import SwiftUI

/// History of a ticket in two tabs: its states (timeline) and every model call with its cost.
struct ItemHistoryView: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    let events: [ItemEvent]
    let jobs: [JobRecord]
    let measurements: [BaseSuiteRun]
    var gateTest = false
    @State private var tab = 0

    private static let roleNames = ["propose": "Đề xuất", "critique": "Phản biện", "synthesise": "Tổng hợp", "implement": "Code",
                                    "review": "Review", "diagnose": "Nhận xét / tổng kết"]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: $tab) {
                Text("Trạng thái (\(events.count))").tag(0)
                Text("Model & chi phí (\(jobs.count + measurements.count))").tag(1)
            }
            .pickerStyle(.segmented)
            .frame(width: 360)
            if tab == 0 {
                StateTimelineView(events: events, gateTest: gateTest)
            } else {
                costTable
            }
        }
    }

    private var costTable: some View {
        let ordered = jobs.sorted { $0.id > $1.id }
        let measureCost: (BaseSuiteRun) -> Double = { run in
            store.priceBook.cost(model: run.detail?.model ?? "", usage: TokenUsage(input: run.detail?.tokens ?? 0)) ?? 0
        }
        let total = ordered.reduce(0) { $0 + $1.costUSD } + measurements.reduce(0) { $0 + measureCost($1) }
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("MODEL & CHI PHÍ CỦA TICKET").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                Spacer()
                Text("Tổng \(total.usdText)").font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundColor(LiquidPalette.accentAmber)
            }
            .padding(.bottom, 8)
            if ordered.isEmpty && measurements.isEmpty {
                Text("Ticket này chưa gọi model nào.").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
            ForEach(ordered) { job in
                let provider = WorkerProvider(rawValue: job.provider)
                let label = provider.flatMap { p in store.models(for: p).first { $0.id == job.model }?.label } ?? job.model
                row(
                    title: Self.roleNames[job.kind] ?? job.kind,
                    model: [provider?.displayName ?? job.provider, label, job.effort.flatMap { WorkerEffort(rawValue: $0)?.label }].compactMap { $0 }.joined(separator: " · "),
                    detail: "\(formatTokens(job.tokensIn)) vào (\(formatTokens(job.tokensCached)) cache) · \(formatTokens(job.tokensOut)) ra · \(job.durationMs / 1000)s",
                    when: StateTimelineView.timeText(job.endedAt ?? job.startedAt),
                    cost: job.costUSD, ok: job.state == "succeeded"
                )
            }
            ForEach(Array(measurements.enumerated()), id: \.offset) { _, run in
                row(
                    title: "Đo \(run.suite)",
                    model: "Soul · \(run.detail?.model ?? "?")",
                    detail: "\(run.detail?.modelCalls ?? 0) lần gọi · \(formatTokens(run.detail?.tokens ?? 0)) token · \(run.score)/\(run.total) đạt",
                    when: StateTimelineView.timeText(run.recordedAt),
                    cost: measureCost(run), ok: true, lowerBound: true
                )
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14)
    }

    private func row(title: String, model: String, detail: String, when: String, cost: Double, ok: Bool, lowerBound: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(ok ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral).frame(width: 8, height: 8).padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                    Text(model).font(.system(size: 12)).foregroundColor(LiquidPalette.accentBlue)
                }
                Text(detail).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text((lowerBound ? "≥ " : "") + cost.usdText).font(.system(size: 12.5, weight: .bold, design: .monospaced)).foregroundColor(LiquidPalette.accentAmber)
                Text(when).font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
        }
        .padding(.vertical, 7)
        .overlay(Rectangle().fill(LiquidPalette.textMuted(scheme).opacity(0.12)).frame(height: 1), alignment: .bottom)
    }

    private func formatTokens(_ n: Int) -> String {
        n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1_000_000) : (n >= 1000 ? "\(n / 1000)k" : "\(n)")
    }
}

/// Result of a measurement ticket: per suite the score, the gate it serves (đạt / chưa đạt, counts summed over every chunk),
/// the failing cases with Soul's answers, then the report of «AI tổng kết».
struct MeasurementResultsPanel: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    let item: ImprovementItem
    let measurements: [BaseSuiteRun]
    @State private var failing: [String: [FailingCase]] = [:]
    @State private var showCases: Set<String> = []

    private var latestBySuite: [BaseSuiteRun] {
        Dictionary(grouping: measurements, by: \.suite).compactMap { $0.value.max { $0.recordedAt < $1.recordedAt } }.sorted { $0.suite < $1.suite }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("KẾT QUẢ ĐO TRÊN MODEL THẬT").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
            if measurements.isEmpty {
                Text(item.state == .measuring ? "Đang đo…" : "Chưa có lượt đo nào. Mở Tổng quan → tích cửa → Lập kế hoạch đo.")
                    .font(.system(size: 12.5)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
            ForEach(latestBySuite, id: \.suite) { run in suiteBlock(run) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14)
        .task(id: measurements.count) {
            let runs = latestBySuite
            let loaded = await Task.detached { Dictionary(uniqueKeysWithValues: runs.map { ($0.suite, MeasurementReport.failingCases(run: $0)) }) }.value
            failing = loaded
        }
    }

    private func suiteBlock(_ run: BaseSuiteRun) -> some View {
        let gates = (store.evolution?.level3Gates ?? []).filter { LevelTracking.testSuite(forGate: $0.name) == run.suite }
        let cases = failing[run.suite] ?? []
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(run.suite).font(.system(size: 13.5, weight: .bold, design: .monospaced)).foregroundColor(LiquidPalette.textPrimary(scheme))
                LiquidPill(text: "\(run.score)/\(run.total) ca đạt", tint: LiquidPalette.accentBlue, filled: true)
                Text("\(StateTimelineView.timeText(run.recordedAt)) · Soul \(run.detail?.model ?? "?") · \(run.detail?.modelCalls ?? 0) lần gọi")
                    .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                Spacer()
            }
            ForEach(gates) { gate in
                let v = LevelTracking.verdict(gateName: gate.name, run: run)
                let color = v.met == true ? LiquidPalette.accentEmerald : (v.met == false ? LiquidPalette.accentCoral : LiquidPalette.accentAmber)
                HStack(spacing: 8) {
                    Text(v.met == true ? "ĐẠT NGƯỠNG" : (v.met == false ? "CHƯA ĐẠT" : "ĐÃ ĐO"))
                        .font(.system(size: 10.5, weight: .bold)).padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(color.opacity(0.18))).foregroundColor(color)
                    Text("Cửa \(gate.name): \(v.line)").font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                    Spacer()
                    Text("levels.md: \(gate.score)/\(gate.maxScore)").font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                }
            }
            if let lines = run.detail?.summaryLines, !lines.isEmpty {
                DisclosureGroup("Tóm tắt từng phần đo (\(lines.count) dòng)") {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(lines, id: \.self) { Text($0).font(.system(size: 11.5, design: .monospaced)).foregroundColor(LiquidPalette.textSecondary(scheme)) }
                    }
                }
                .font(.system(size: 12))
            }
            if !cases.isEmpty {
                Button(showCases.contains(run.suite) ? "Ẩn \(cases.count) ca trượt / không đo được" : "Xem \(cases.count) ca trượt / không đo được") {
                    if showCases.contains(run.suite) { showCases.remove(run.suite) } else { showCases.insert(run.suite) }
                }
                .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundColor(LiquidPalette.accentCoral).pointerCursor()
                if showCases.contains(run.suite) {
                    ForEach(cases, id: \.id) { c in caseCard(c) }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func caseCard(_ c: FailingCase) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(c.id).font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundColor(LiquidPalette.accentCoral)
                Text(c.outcome).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                if !c.ability.isEmpty { Text(c.ability).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme)).lineLimit(1) }
            }
            ForEach(c.notes, id: \.self) { MarkdownText("Lý do chấm: \($0)").font(.system(size: 12)).foregroundColor(LiquidPalette.textPrimary(scheme)) }
            ForEach(Array(c.turns.prefix(3).enumerated()), id: \.offset) { _, t in
                Text("Sếp: \(t.input)").font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme)).lineLimit(2)
                Text("Soul: \(t.answer)").font(.system(size: 11.5)).foregroundColor(LiquidPalette.textPrimary(scheme)).lineLimit(3)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 10)
    }
}

/// The report «AI tổng kết» wrote after a measurement: was it measured right, against the threshold and last time, why cases
/// failed, what to do next (ticked proposals become tickets). Without one, the owner can ask for it here.
struct MeasurementReportSection: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    let item: ImprovementItem
    let measurements: [BaseSuiteRun]
    @State private var provider: WorkerProvider = .claude
    @State private var model = "claude-sonnet-5-5"
    @State private var effort: WorkerEffort = .medium
    @State private var picked: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("BÁO CÁO TỔNG KẾT LƯỢT ĐO").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                Spacer()
                if let r = store.measureReports[item.id] {
                    Text("\(r.provider) · \(r.model) · \(StateTimelineView.timeText(r.createdAt)) · \(r.costUSD.usdText)")
                        .font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
                }
            }
            if store.reportRunning.contains(item.id) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("AI tổng kết đang đọc kết quả và viết báo cáo…").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                }
            } else if let r = store.measureReports[item.id] {
                MarkdownDocument(r.commentary, baseSize: 12.5)
                if !r.proposals.isEmpty {
                    Text("Đề xuất việc tiếp theo").font(.system(size: 13, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme)).padding(.top, 4)
                    ForEach(r.proposals) { p in
                        HStack(alignment: .top, spacing: 8) {
                            Toggle("", isOn: Binding(get: { picked.contains(p.title) }, set: { if $0 { picked.insert(p.title) } else { picked.remove(p.title) } }))
                                .toggleStyle(.checkbox).labelsHidden()
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(p.title).font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                                    if !p.gate.isEmpty { LiquidPill(text: p.gate, tint: LiquidPalette.accentAmber) }
                                }
                                MarkdownText("\(p.problem) → **\(p.fix)**").font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
                            }
                        }
                    }
                    Button {
                        store.createItems(from: r.proposals.filter { picked.contains($0.title) }, scan: nil)
                        picked = []
                    } label: {
                        Label("Tạo \(picked.count) ticket", systemImage: "plus.circle.fill")
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                    .disabled(picked.isEmpty)
                }
                askAgain(label: "Viết lại báo cáo")
            } else {
                Text("Chưa có báo cáo. Chọn model rồi bấm để AI đọc kết quả, ca trượt và câu trả lời của Soul.")
                    .font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme))
                askAgain(label: "Viết báo cáo tổng kết")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14)
        .onAppear {
            provider = store.defaultAIProvider
            model = store.defaultAIModel
            effort = store.defaultAIEffort
        }
    }

    private func askAgain(label: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            ModelPickerRow(provider: $provider, model: $model, effort: $effort, providerWidth: 92, modelWidth: 180, effortWidth: 92, remember: "measure.report")
            Button(label) {
                let latest = Dictionary(grouping: measurements, by: \.suite).compactMap { $0.value.max { $0.recordedAt < $1.recordedAt } }
                store.runMeasurementReport(item: item, runs: latest, provider: provider, model: model, effort: provider == .agy ? nil : effort)
            }
            .buttonStyle(LiquidGlassButtonStyle())
            .disabled(measurements.isEmpty || store.reportRunning.contains(item.id) || store.isStopped)
            Spacer()
        }
    }
}

/// Ticket made from a review round (owner 02/12/2026: one ticket holds every issue the owner picked).
/// Top: one card per issue (V1, V2…) with its state before / after the change at a glance, details folded, «Tách ra ticket sau».
/// Below: the real messages sent again, judged per issue, next to the answer Soul gave in real use. The «Kỳ vọng» gate reads
/// the «after» run.
struct ExpectationPanel: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    let item: ImprovementItem
    let spec: ExpectationSpec
    let measurements: [BaseSuiteRun]
    /// The ticket's tabs show the issues on «Tổng quan» and the messages sent again on «Đo & Cửa».
    enum Part { case all, issues, tests }
    var part: Part = .all
    @State private var soulModel = ""
    @State private var judgeModel = "claude-sonnet-5-5"
    @State private var before: [String: ExpectationVerdict] = [:]
    @State private var after: [String: ExpectationVerdict] = [:]
    @State private var openIssues: Set<Int> = []
    @State private var issueFilter = 0
    @State private var moving: Int?

    private var suite: String { Expectations.suiteId(itemId: item.id) }
    private var several: Bool { spec.issues.count > 1 }
    private func latest(_ phase: String) -> BaseSuiteRun? {
        measurements.filter { $0.suite == suite && $0.phase == phase }.max { $0.recordedAt < $1.recordedAt }
    }
    private var activeCount: Int { spec.numberedIssues.filter { $0.issue.active }.count }

    private enum IssueStatus { case met, unmet, untested, noTest, moved }

    private func status(_ n: (number: Int, issue: TicketIssue), after r: IssueResult?) -> IssueStatus {
        if !n.issue.active { return .moved }
        guard let r, r.total > 0, !n.issue.expectations.isEmpty else { return .noTest }
        if r.judged < r.total { return .untested }
        return r.passed == r.total ? .met : .unmet
    }

    private func color(_ s: IssueStatus) -> Color {
        switch s {
        case .met: return LiquidPalette.accentEmerald
        case .unmet: return LiquidPalette.accentCoral
        case .untested: return LiquidPalette.accentAmber
        case .noTest, .moved: return LiquidPalette.textMuted(scheme)
        }
    }

    private func label(_ s: IssueStatus) -> String {
        switch s {
        case .met: return "Đạt"
        case .unmet: return "Chưa đạt"
        case .untested: return "Chưa test sau sửa"
        case .noTest: return "Không có tin để test"
        case .moved: return "Đã tách"
        }
    }

    var body: some View {
        let beforeR = Dictionary(uniqueKeysWithValues: Expectations.issueResults(spec: spec, verdicts: before).map { ($0.number, $0) })
        let afterR = Dictionary(uniqueKeysWithValues: Expectations.issueResults(spec: spec, verdicts: after).map { ($0.number, $0) })
        return VStack(alignment: .leading, spacing: 14) {
            if several, part != .tests { issueBoard(beforeR: beforeR, afterR: afterR) }
            if !spec.activeTests.isEmpty, part != .issues { testSection }
        }
        .onAppear {
            let ids = Set(store.soulModelOptions.map(\.id))
            if let saved = store.rememberedModel("expect.soul"), ids.contains(saved) { soulModel = saved }
            if let saved = store.rememberedModel("expect.judge"), ids.contains(saved) { judgeModel = saved }
            if soulModel.isEmpty { soulModel = store.soulModelOptions.first?.id ?? "" }
            if judgeModel == soulModel { judgeModel = store.soulModelOptions.first { $0.id != soulModel }?.id ?? judgeModel }
        }
        .onChange(of: soulModel) { store.rememberModel("expect.soul", $0) }
        .onChange(of: judgeModel) { store.rememberModel("expect.judge", $0) }
        .task(id: "\(measurements.count)-\(spec.issues.map { $0.movedTo ?? 0 })") {
            let b = latest("before"), a = latest("after"), spec = spec
            let loaded = await Task.detached { (b.map { Expectations.verdicts(run: $0, spec: spec) } ?? [:], a.map { Expectations.verdicts(run: $0, spec: spec) } ?? [:]) }.value
            before = loaded.0
            after = loaded.1
        }
        .alert("Tách vấn đề ra ticket sau?", isPresented: Binding(get: { moving != nil }, set: { if !$0 { moving = nil } })) {
            Button("Tách ra ticket nháp") { if let n = moving { store.moveIssueToLater(item: item, number: n) }; moving = nil }
            Button("Huỷ", role: .cancel) { moving = nil }
        } message: {
            let title = moving.flatMap { n in spec.numberedIssues.first { $0.number == n }?.issue.title } ?? ""
            Text("V\(moving ?? 0) «\(title)» rời ticket #\(item.id): cổng «Kỳ vọng» không tính nó nữa, và nó thành một ticket nháp riêng cho vòng sau. Code đã sửa trong worktree không bị đụng tới.")
        }
    }

    // MARK: Issues at a glance

    private func issueBoard(beforeR: [Int: IssueResult], afterR: [Int: IssueResult]) -> some View {
        let all = spec.numberedIssues
        let states = all.map { status($0, after: afterR[$0.number]) }
        let count = { (s: IssueStatus) in states.filter { $0 == s }.count }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("CÁC VẤN ĐỀ TRONG TICKET (\(activeCount))").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                Spacer()
                ForEach([IssueStatus.met, .unmet, .untested, .noTest, .moved], id: \.self) { s in
                    if count(s) > 0 { LiquidPill(text: "\(label(s)) \(count(s))", dotColor: color(s)) }
                }
                Button(openIssues.count == all.count ? "Thu gọn hết" : "Mở hết") {
                    openIssues = openIssues.count == all.count ? [] : Set(all.map(\.number))
                }
                .buttonStyle(LiquidGlassButtonStyle())
            }
            // Progress strip: one segment per issue, coloured by its state after the change.
            HStack(spacing: 3) {
                ForEach(Array(zip(all, states)), id: \.0.number) { n, s in
                    RoundedRectangle(cornerRadius: 3).fill(color(s).opacity(s == .moved ? 0.25 : 0.85)).frame(height: 6)
                        .help("V\(n.number) \(n.issue.title): \(label(s))")
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 10, alignment: .top)], alignment: .leading, spacing: 10) {
                ForEach(Array(zip(all, states)), id: \.0.number) { n, s in
                    issueCard(n, status: s, before: beforeR[n.number], after: afterR[n.number])
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14)
    }

    private func issueCard(_ n: (number: Int, issue: TicketIssue), status s: IssueStatus, before b: IssueResult?, after a: IssueResult?) -> some View {
        let open = openIssues.contains(n.number)
        let issue = n.issue
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 8) {
                Text("V\(n.number)")
                    .font(.system(size: 12, weight: .heavy, design: .rounded)).foregroundColor(.white)
                    .frame(width: 30, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6).fill(color(s)))
                VStack(alignment: .leading, spacing: 4) {
                    Text(issue.title).font(.system(size: 13, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                        .strikethrough(!issue.active).lineLimit(open ? nil : 2)
                    HStack(spacing: 5) {
                        LiquidPill(text: issue.itemKind.label, tint: LiquidPalette.accentBlue)
                        if !issue.gate.isEmpty { LiquidPill(text: issue.gate, tint: LiquidPalette.accentAmber) }
                    }
                }
                Spacer(minLength: 0)
                Text(label(s)).font(.system(size: 10.5, weight: .bold)).foregroundColor(color(s))
            }
            if issue.active, !issue.expectations.isEmpty {
                HStack(spacing: 10) {
                    resultChip("Trước", b)
                    Image(systemName: "arrow.right").font(.system(size: 9)).foregroundColor(LiquidPalette.textMuted(scheme))
                    resultChip("Sau", a)
                    Spacer()
                    Text("\(issue.expectations.count) kỳ vọng · \(spec.tests(ofIssue: n.number).count) tin")
                        .font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
                }
            }
            if !open, !issue.problem.isEmpty {
                Text(issue.problem).font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme)).lineLimit(2)
            }
            if open {
                VStack(alignment: .leading, spacing: 6) {
                    if !issue.problem.isEmpty { MarkdownText("**Vấn đề:** \(issue.problem)").font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme)) }
                    if !issue.fix.isEmpty { MarkdownText("**Hướng sửa:** \(issue.fix)").font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme)) }
                    if !issue.expectations.isEmpty {
                        Text("Kỳ vọng").font(.system(size: 11.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                        ForEach(Array(issue.expectations.enumerated()), id: \.offset) { i, e in
                            MarkdownText("\(i + 1). \(e)").font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        }
                    }
                    if !issue.evidenceNotes.isEmpty {
                        Text("Bằng chứng").font(.system(size: 11.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                        ForEach(Array(issue.evidenceNotes.enumerated()), id: \.offset) { _, e in
                            Text(e.hasPrefix("- ") ? String(e.dropFirst(2)) : e).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                Button(open ? "Thu gọn" : "Chi tiết") {
                    if open { openIssues.remove(n.number) } else { openIssues.insert(n.number) }
                }
                .buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold)).foregroundColor(LiquidPalette.accentBlue).pointerCursor()
                if !issue.expectations.isEmpty, issue.active, part == .all {
                    Button("Xem tin test") { issueFilter = n.number }
                        .buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold)).foregroundColor(LiquidPalette.accentBlue).pointerCursor()
                }
                Spacer()
                if let to = issue.movedTo {
                    Button("Mở ticket #\(to)") { store.focusItemId = to }
                        .buttonStyle(LiquidGlassButtonStyle())
                } else if activeCount > 1, !item.state.isTerminal {
                    Button { moving = n.number } label: { Label("Tách ra ticket sau", systemImage: "arrow.uturn.right") }
                        .buttonStyle(LiquidGlassButtonStyle())
                        .disabled(store.round.running)
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(issue.active ? 1 : 0.5)
        .liquidGlassCard(cornerRadius: 11, highlighted: issueFilter == n.number)
    }

    private func resultChip(_ title: String, _ r: IssueResult?) -> some View {
        let text: String
        let tint: Color
        if let r, r.judged > 0 {
            text = "\(title): \(r.passed)/\(r.total) tin đạt"
            tint = r.passed == r.total && r.judged == r.total ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral
        } else {
            text = "\(title): chưa test"
            tint = LiquidPalette.textMuted(scheme)
        }
        return Text(text).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundColor(tint)
    }

    // MARK: Messages sent again

    private var testSection: some View {
        let tests = issueFilter == 0 ? spec.activeTests : spec.tests(ofIssue: issueFilter).filter { t in spec.activeTests.contains(t) }
        let passed = spec.activeTests.filter { Expectations.meets($0, spec: spec, verdict: after[Expectations.taskId($0)]) == true }.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("KỲ VỌNG & TEST LẠI TRÊN TIN NHẮN THẬT").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                Spacer()
                if let a = latest("after") {
                    LiquidPill(text: "Sau sửa: \(passed)/\(spec.activeTests.count) tin đạt · \(StateTimelineView.timeText(a.recordedAt))",
                               tint: passed == spec.activeTests.count ? LiquidPalette.accentEmerald : LiquidPalette.accentAmber, filled: true)
                }
            }
            if !several {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array((spec.numberedIssues.first?.issue.expectations ?? []).enumerated()), id: \.offset) { i, e in
                        MarkdownText("\(i + 1). \(e)").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary(scheme))
                    }
                }
            }
            HStack(spacing: 8) {
                Text("Soul trả lời bằng").font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
                Picker("", selection: $soulModel) { ForEach(store.soulModelOptions, id: \.id) { Text($0.label).tag($0.id) } }
                    .labelsHidden().frame(width: 190)
                Text("người chấm").font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
                Picker("", selection: $judgeModel) { ForEach(store.soulModelOptions, id: \.id) { Text($0.label).tag($0.id) } }
                    .labelsHidden().frame(width: 190)
                Spacer()
                Button("Test trước (main)") { store.prepareExpectationTest(item: item, phase: "before", soulModel: soulModel, judgeModel: judgeModel) }
                    .buttonStyle(LiquidGlassButtonStyle())
                    .disabled(store.round.running || store.isStopped || soulModel.isEmpty)
                Button("Test sau (worktree)") { store.prepareExpectationTest(item: item, phase: "after", soulModel: soulModel, judgeModel: judgeModel) }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                    .disabled(store.round.running || store.isStopped || item.worktreePath == nil || soulModel.isEmpty)
                    .help(item.worktreePath == nil ? "Chưa có worktree: chạy bước Code trước" : "Gửi lại các tin nhắn cho bản sửa và nhờ người chấm kiểm từng kỳ vọng")
            }
            if soulModel == judgeModel {
                Text("Người chấm phải khác model trả lời của Soul.").font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentCoral)
            }
            Text("Mỗi lần test gửi lại tất cả \(spec.activeTests.count) tin của các vấn đề còn trong ticket, trong môi trường đo cô lập: không có ký ức thật, lịch hay tài liệu riêng của sếp (chỉ có ký ức tổng hợp của bộ nền). Tin nhắn cần những thứ đó có thể không tái hiện đúng.")
                .font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
            if several {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        filterChip("Tất cả (\(spec.activeTests.count))", tag: 0)
                        ForEach(spec.numberedIssues.filter { $0.issue.active && !$0.issue.expectations.isEmpty }, id: \.number) { n in
                            filterChip("V\(n.number) · \(spec.tests(ofIssue: n.number).count) tin", tag: n.number)
                        }
                    }
                }
            }
            ForEach(tests) { t in testCard(t) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14)
    }

    private func filterChip(_ text: String, tag: Int) -> some View {
        Button { issueFilter = tag } label: {
            Text(text).font(.system(size: 11.5, weight: .semibold))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .foregroundColor(issueFilter == tag ? .white : LiquidPalette.textSecondary(scheme))
                .background(Capsule().fill(issueFilter == tag ? LiquidPalette.accentBlue : LiquidPalette.textMuted(scheme).opacity(0.12)))
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    private func testCard(_ t: ExpectationTest) -> some View {
        let id = Expectations.taskId(t)
        let tags = spec.numberedIssues.filter { $0.issue.active && $0.issue.evidence.contains(t.turnId) && !$0.issue.expectations.isEmpty }.map(\.number)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if several {
                    ForEach(tags, id: \.self) { n in
                        Text("V\(n)").font(.system(size: 10, weight: .heavy, design: .rounded)).foregroundColor(.white)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 4).fill(LiquidPalette.accentBlue))
                    }
                }
                Text("Lượt \(t.turnId)\(t.context.isEmpty ? "" : " · có \(t.context.count) tin trước làm ngữ cảnh")")
                    .font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
            Text("Sếp: \(t.input)").font(.system(size: 13, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme)).textSelection(.enabled)
            HStack(alignment: .top, spacing: 10) {
                answerColumn("Lúc dùng thật", test: t, answer: t.oldAnswer, verdict: nil)
                answerColumn("Trước sửa (main)", test: t, answer: before[id]?.answer, verdict: before[id])
                answerColumn("Sau sửa (worktree)", test: t, answer: after[id]?.answer, verdict: after[id])
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 10)
    }

    private func answerColumn(_ title: String, test: ExpectationTest, answer: String?, verdict: ExpectationVerdict?) -> some View {
        let active = Set(spec.numberedIssues.filter { $0.issue.active }.map(\.number))
        let shown = (verdict?.items ?? []).filter { active.contains($0.issue) && (issueFilter == 0 || $0.issue == issueFilter) }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 11, weight: .bold)).foregroundColor(LiquidPalette.textMuted(scheme))
                if let v = verdict {
                    if let p = Expectations.meets(test, spec: spec, verdict: v) {
                        Text(p ? "ĐẠT" : "CHƯA ĐẠT").font(.system(size: 10, weight: .bold))
                            .foregroundColor(p ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral)
                    } else if let e = v.error {
                        Text(e).font(.system(size: 10)).foregroundColor(LiquidPalette.accentAmber).lineLimit(1)
                    }
                }
            }
            if let answer {
                MarkdownText(answer.isEmpty ? "_(không trả lời)_" : answer).font(.system(size: 12)).foregroundColor(LiquidPalette.textPrimary(scheme))
                    .lineLimit(8).textSelection(.enabled)
            } else {
                Text("Chưa test").font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme)).italic()
            }
            ForEach(Array(shown.enumerated()), id: \.offset) { _, it in
                HStack(alignment: .top, spacing: 4) {
                    Image(systemName: it.pass ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .font(.system(size: 11)).foregroundColor(it.pass ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral)
                    Text((several ? "V\(it.issue) · " : "") + (it.note.isEmpty ? it.text : "\(it.text) — \(it.note)"))
                        .font(.system(size: 11)).foregroundColor(LiquidPalette.textSecondary(scheme))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
