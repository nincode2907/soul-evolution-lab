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
            ModelPickerRow(provider: $provider, model: $model, effort: $effort, providerWidth: 92, modelWidth: 180, effortWidth: 92)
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
