import Foundation
import SoulLabKit
import SwiftUI

/// What the confirmation sheet shows before a measurement may start. Nothing runs until the owner presses the confirm button
/// of this exact plan (the engine records a permit for it and the runner refuses to start without one).
struct PendingMeasurement: Identifiable {
    let id = UUID()
    let item: ImprovementItem
    let plan: MeasurementPlan
    let spend: MeasurementSpend
    let commands: [String]
    let requests: [SuiteRequest]
    var ownerActivity: OwnerActivity?
}

/// State and actions of the improvement round beyond the item pipeline: gates, measurement plans, evidence, findings, exports.
/// All logic lives in SoulLabKit; this class only runs it off the main thread and publishes the result.
@MainActor
final class RoundStore: ObservableObject {
    @Published var gates: [Int64: GateReport] = [:]
    @Published var behindMain: [Int64: Int] = [:]
    @Published var suites: [SuiteInfo] = []
    /// «~84 lần gọi/lượt (đã đo 7 lượt lưu)» per suite id: typical cost from stored runs, or an honest guess.
    @Published var costLines: [String: String] = [:]
    @Published var pending: PendingMeasurement?
    @Published var running = false
    @Published var progressText = ""
    @Published var exportBundle: ExportBundle?
    @Published var exportItemTitle = ""
    @Published var batchPlan: BatchPlan?
    /// When the owner chatted recently: the time the next chunk may start (countdown in the top bar) and which chunk.
    @Published var waitUntil: Date?
    @Published var waitChunk = ""
    /// The ticket being measured now (its own cost shows in the top bar).
    @Published var runningItemId: Int64?
    /// «AI tổng kết» picked in the confirmation sheet: after the measurement it writes the report into the ticket. nil = none.
    @Published var summaryChoice: (provider: WorkerProvider, model: String, effort: WorkerEffort?)?
    /// Ticket of the last message, for the «Xem» button of the banner.
    var lastItemId: Int64?
    /// Called after a measurement is stored: the lab then writes the report with `summaryChoice`.
    var onMeasured: (ImprovementItem, [BaseSuiteRun], (provider: WorkerProvider, model: String, effort: WorkerEffort?)?) -> Void = { _, _, _ in }
    /// Called when a measurement ends, whatever the outcome, or its plan is dropped (temporary suites are removed then).
    var onEnded: (ImprovementItem) -> Void = { _ in }

    private let engine: ImprovementEngine
    private let db: LabDatabase
    var report: (_ error: String?, _ success: String?) -> Void = { _, _ in }
    var onChange: () -> Void = {}
    var onLogPath: (String) -> Void = { _ in }

    init(engine: ImprovementEngine, db: LabDatabase) {
        self.engine = engine
        self.db = db
    }

    // MARK: Refresh (off the main thread: git and file scans)

    func refresh(project: Project?, items: [ImprovementItem]) {
        guard let project else { return }
        let waiting = items.filter { $0.projectId == project.id && ($0.state == .resultReady) }
        let engineRef = engine
        Task.detached(priority: .userInitiated) {
            var g: [Int64: GateReport] = [:]
            var behind: [Int64: Int] = [:]
            for item in waiting {
                g[item.id] = engineRef.gateReport(project: project, item: item)
                behind[item.id] = engineRef.commitsBehindMain(project: project, item: item)
            }
            let suites = engineRef.suiteRegistry(for: project)
            let stored = engineRef.storedSuiteCosts(for: project)
            var costs: [String: String] = [:]
            for s in suites {
                let e = SuiteCost.estimate(suite: s, stored: stored)
                costs[s.id] = "~\(e.callsPerRun) lần gọi/lượt (\(e.basis))"
            }
            let gates = g, behindCopy = behind, costCopy = costs
            await MainActor.run {
                self.gates = gates
                self.behindMain = behindCopy
                self.suites = suites
                self.costLines = costCopy
            }
        }
    }

    func suite(_ id: String) -> SuiteInfo? { suites.first { $0.id == id } }

    // MARK: Measurement

    /// Step 1: build the plan and show it. Starts nothing.
    func prepare(project: Project, item: ImprovementItem, phase: String, requests: [SuiteRequest], allowUnknownOwner: Bool, soulModel: String? = nil, judgeModel: String? = nil) {
        let engineRef = engine
        Task.detached(priority: .userInitiated) {
            do {
                let p = try engineRef.planMeasurement(project: project, item: item, phase: phase, requests: requests, allowUnknownOwnerActivity: allowUnknownOwner, soulModel: soulModel, judgeModel: judgeModel)
                let activity = OwnerFirst.evaluate(probe: MySQLOwnerActivityProbe(paths: engineRef.paths), requiredIdleSeconds: p.plan.ownerIdleSeconds)
                await MainActor.run {
                    self.pending = PendingMeasurement(item: item, plan: p.plan, spend: p.spend, commands: p.commands, requests: requests, ownerActivity: activity)
                }
            } catch {
                await MainActor.run { self.report(error.localizedDescription, nil) }
            }
        }
    }

    func cancelPending() {
        if let p = pending { onEnded(p.item) }
        pending = nil
    }

    /// Step 2: the owner's confirmation. Only this method records the permit and runs the plan.
    func confirmAndRun(project: Project) {
        guard let p = pending, !running else { return }
        pending = nil
        runPlan(project: project, item: p.item, plan: p.plan, summary: summaryChoice, completion: nil)
    }

    /// A ticket's test plan the owner approved once (owner 02/12/2026): planned and run at once, no confirmation sheet.
    /// `completion(true)` when the measurement was stored.
    func runApproved(project: Project, item: ImprovementItem, phase: String, requests: [SuiteRequest], soulModel: String?, judgeModel: String?,
                     completion: @escaping (Bool) -> Void) {
        guard !running else { report("Đang có lượt đo khác: test của #\(item.id) chờ lượt đó xong rồi chạy lại.", nil); completion(false); return }
        let engineRef = engine
        Task.detached(priority: .userInitiated) {
            do {
                let p = try engineRef.planMeasurement(project: project, item: item, phase: phase, requests: requests, allowUnknownOwnerActivity: false,
                                                      soulModel: soulModel, judgeModel: judgeModel)
                await MainActor.run { self.runPlan(project: project, item: item, plan: p.plan, summary: nil, completion: completion) }
            } catch {
                await MainActor.run { self.report(error.localizedDescription, nil); self.onEnded(item); completion(false) }
            }
        }
    }

    private func runPlan(project: Project, item: ImprovementItem, plan: MeasurementPlan,
                         summary: (provider: WorkerProvider, model: String, effort: WorkerEffort?)?, completion: ((Bool) -> Void)?) {
        running = true
        runningItemId = item.id
        progressText = "Bắt đầu: kiểm lượt chat gần nhất của sếp…"
        let engineRef = engine
        // A gate re-test ticket shows where it is: Nháp → Đang đo → Đã đo (its own states; improvement tickets keep theirs).
        let isGateTest = item.title.hasPrefix(LabStore.gateTestPrefix)
        if isGateTest { try? engineRef.db.transitionItem(id: item.id, to: .measuring, actor: "engine", note: "Đang đo trên model thật (\(plan.soulModel ?? "model trong .env"))") }
        Task.detached(priority: .userInitiated) {
            do {
                let runs = try engineRef.confirmAndRunMeasurement(
                    project: project, item: item, plan: plan,
                    onProgress: { ev in Task { @MainActor in self.progress(ev) } },
                    onLogPathReady: { path in Task { @MainActor in self.onLogPath(path) } }
                )
                if plan.phase == "lead" { _ = try? engineRef.recordLeadRemeasure(project: project, item: item, runs: runs) }
                if isGateTest {
                    try? engineRef.db.transitionItem(id: item.id, to: .resultReady, actor: "engine",
                                                     note: "Đã đo: " + runs.map { "\($0.suite) \($0.score)/\($0.total)" }.joined(separator: ", "))
                }
                await MainActor.run {
                    self.running = false
                    self.runningItemId = nil
                    self.waitUntil = nil
                    self.progressText = ""
                    self.lastItemId = item.id
                    self.report(nil, "Đo xong #\(item.id) \(runs.count) bộ (\(runs.map { "\($0.suite) \($0.score)/\($0.total)" }.joined(separator: ", ")))\(summary == nil ? "." : ". Đang viết báo cáo tổng kết…")")
                    self.onEnded(item)
                    self.onChange()
                    self.onMeasured(item, runs, summary)
                    completion?(true)
                }
            } catch {
                if isGateTest { try? engineRef.db.transitionItem(id: item.id, to: .failed, actor: "engine", note: error.localizedDescription) }
                await MainActor.run {
                    self.running = false
                    self.runningItemId = nil
                    self.waitUntil = nil
                    self.progressText = ""
                    self.lastItemId = item.id
                    self.report(error.localizedDescription, nil)
                    self.onEnded(item)
                    self.onChange()
                    completion?(false)
                }
            }
        }
    }

    private func progress(_ ev: MeasurementProgress) {
        progressText = Self.describe(ev)
        if case .waitingOwner(let c, let s) = ev {
            waitUntil = Date().addingTimeInterval(Double(s))
            waitChunk = c
        } else {
            waitUntil = nil
        }
    }

    static func describe(_ e: MeasurementProgress) -> String {
        switch e {
        case .waitingQueue(let c): return "Đang chờ lượt đo của cả máy (\(c))…"
        case .waitingOwner(let c, let s): return "Sếp vừa chat: chờ thêm \(max(1, s / 60)) phút trước khi chạy \(c)…"
        case .unknownOwner(let r): return "Không đọc được lượt chat của sếp: \(r)"
        case .running(let c, let n, let of): return "Đang đo \(c) (\(n)/\(of))…"
        case .chunkDone(let c, let calls): return "Xong \(c): \(calls) lần gọi model."
        case .retryingUnmeasured(let t): return "Đo bù \(t.count) ca chưa đo được…"
        case .finished: return "Xong."
        }
    }

    // MARK: Evidence and decisions

    private func background(_ okMessage: String, _ work: @escaping @Sendable () throws -> Void) {
        Task.detached(priority: .userInitiated) {
            do {
                try work()
                await MainActor.run { self.report(nil, okMessage); self.onChange() }
            } catch {
                await MainActor.run { self.report(error.localizedDescription, nil); self.onChange() }
            }
        }
    }

    func runTests(project: Project, item: ImprovementItem) {
        let e = engine
        running = true
        progressText = "Đang chạy bộ test đầy đủ trên worktree (vài phút)…"
        Task.detached(priority: .userInitiated) {
            do {
                let note = try e.runProjectTests(project: project, item: item) { p in Task { @MainActor in self.onLogPath(p) } }
                await MainActor.run { self.running = false; self.progressText = ""; self.report(note.status == .ok ? nil : "Test: \(note.summary)", note.status == .ok ? "Test: \(note.summary)" : nil); self.onChange() }
            } catch {
                await MainActor.run { self.running = false; self.progressText = ""; self.report(error.localizedDescription, nil); self.onChange() }
            }
        }
    }

    func pasteTestOutput(project: Project, item: ImprovementItem, text: String) {
        let e = engine
        background("Đã ghi kết quả test từ bản dán.") { _ = try e.recordTestOutput(project: project, item: item, output: text) }
    }

    func recordRatchet(project: Project, item: ImprovementItem) {
        let e = engine
        background("Đã đếm khóa trần regex.") { _ = try e.recordRatchet(project: project, item: item) }
    }

    func syncWithMain(project: Project, item: ImprovementItem) {
        let e = engine
        background("Đã kéo main vào worktree. Đo lại trước/sau.") { _ = try e.syncWithMain(project: project, item: item) }
    }

    func disposition(project: Project, item: ImprovementItem, findingId: String, _ d: ReviewFinding.Disposition, reason: String) {
        do {
            try RoundLedger(db: db).setDisposition(projectId: project.id, itemId: item.id, findingId: findingId, d, reason: reason)
            onChange()
        } catch {
            report(error.localizedDescription, nil)
        }
    }

    func waive(project: Project, item: ImprovementItem, checkId: String, reason: String) {
        do {
            try RoundLedger(db: db).addWaiver(projectId: project.id, itemId: item.id, checkId: checkId, reason: reason)
            onChange()
        } catch {
            report(error.localizedDescription, nil)
        }
    }

    func agentClaim(project: Project, item: ImprovementItem, text: String, by: String) {
        let e = engine
        background("Đã ghi lời khai của agent (tách khỏi số đo của lead).") { _ = try e.recordAgentClaim(project: project, item: item, claim: text, by: by) }
    }

    /// The item's own suite(s) (what it is supposed to improve). Saved as the newest plan meta;
    /// a batch approval that was recorded earlier keeps its flag.
    func setOwnSuite(project: Project, item: ImprovementItem, suiteId: String, on: Bool) {
        let l = ledger()
        var meta = l.planMeta(itemId: item.id) ?? PlanMeta()
        meta.ownSuites.removeAll { $0 == suiteId }
        if on { meta.ownSuites.append(suiteId) }
        try? l.setPlanMeta(projectId: project.id, itemId: item.id, meta)
        onChange()
    }

    func findings(item: ImprovementItem) -> [ReviewFinding] { RoundLedger(db: db).findings(itemId: item.id) }
    func ledger() -> RoundLedger { RoundLedger(db: db) }

    func config(project: Project) -> RoundConfig { engine.roundConfig(for: project) }

    func saveConfig(project: Project, _ c: RoundConfig) {
        do { try c.save(db: db, projectId: project.id); report(nil, "Đã lưu cấu hình đợt cải tiến."); onChange() } catch { report(error.localizedDescription, nil) }
    }

    // MARK: Exports (text the owner or lead applies; the lab never writes soul-core files, Q23)

    func prepareExport(project: Project, item: ImprovementItem) {
        let e = engine
        Task.detached(priority: .userInitiated) {
            let b = e.exportBundle(project: project, item: item)
            await MainActor.run { self.exportBundle = b; self.exportItemTitle = item.title }
        }
    }

    // MARK: Several items at once

    func buildBatch(project: Project, items: [ImprovementItem]) {
        let e = engine
        let ledger = RoundLedger(db: db)
        Task.detached(priority: .userInitiated) {
            let config = e.roundConfig(for: project)
            let suites = e.suiteRegistry(for: project)
            let stored = e.storedSuiteCosts(for: project)
            // Estimate only (no cap): one «before» and one «after» run of the regression suites and the item's own suites.
            func estimate(own: [String]) -> Int {
                Set(config.regressionSuites + own).compactMap { id in suites.first { $0.id == id } }
                    .reduce(0) { $0 + 2 * SuiteCost.estimate(suite: $1, stored: stored).callsPerRun }
            }
            let plans = items.compactMap { item -> BatchItemSpec? in
                let latest = try? e.db.latestPlan(itemId: item.id)
                let meta = ledger.planMeta(itemId: item.id)
                let files = meta?.expectedFiles.isEmpty == false ? meta!.expectedFiles : RoundPlanner.expectedFiles(fromPlanCard: latest?.cardText ?? "")
                return BatchItemSpec(itemId: item.id, title: item.title, kind: item.kind, task: item.summary, expectedFiles: files, ownSuites: meta?.ownSuites ?? [], estimatedCalls: estimate(own: meta?.ownSuites ?? []))
            }
            let plan = RoundPlanner.build(specs: plans, config: config)
            await MainActor.run { self.batchPlan = plan }
        }
    }

    func approveBatch(project: Project, approved: Set<Int64>) {
        guard let plan = batchPlan else { return }
        do {
            let ids = try RoundPlanner.recordApproval(plan: plan, approved: approved, projectId: project.id, ledger: RoundLedger(db: db))
            batchPlan = nil
            report(nil, ids.isEmpty ? "Không duyệt mục nào." : "Đã duyệt \(ids.count)/\(plan.rows.count) mục. Gộp theo thứ tự: \(plan.mergeOrder.filter { ids.contains($0) }.map { "#\($0)" }.joined(separator: " → ")).")
            onChange()
        } catch {
            report(error.localizedDescription, nil)
        }
    }
}
