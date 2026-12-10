import Foundation

/// A tiny cache for the scan of stored `result.json` files (about 4 MB in 40 files): the Merge lock is recomputed on every refresh.
private enum EvalScanCache {
    static let lock = NSLock()
    nonisolated(unsafe) static var flaky: [String: (at: Date, value: FlakyRegistry)] = [:]
    nonisolated(unsafe) static var costs: [String: (at: Date, value: [String: (calls: [Int], tasks: [Int])])] = [:]
}

/// Set while a measurement script of the lab is running, so STOP can also stop the evaluation container
/// (killing the script alone leaves `docker run` spending model calls).
enum MeasurementActivity {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var active = 0
    static func begin() { lock.lock(); active += 1; lock.unlock() }
    static func end() { lock.lock(); active = max(0, active - 1); lock.unlock() }
    static var isActive: Bool { lock.lock(); defer { lock.unlock() }; return active > 0 }
}

extension EvalScanCache {
    /// A new result.json changes what is known about noise and cost: forget the cached scans.
    static func invalidate() {
        lock.lock(); flaky = [:]; costs = [:]; lock.unlock()
    }
}

extension ImprovementEngine {
    // MARK: Project settings and registries

    public func project(of item: ImprovementItem) -> Project? {
        (try? db.listProjects())?.first { $0.id == item.projectId }
    }

    public func roundConfig(for project: Project) -> RoundConfig {
        RoundConfig.load(db: db, project: project)
    }

    public func evalRoot(for project: Project) -> String {
        (project.repoPath as NSString).appendingPathComponent("storage/app/private/eval")
    }

    public func suiteRegistry(for project: Project) -> [SuiteInfo] {
        SuiteRegistry.load(repoPath: project.repoPath)
    }

    public func flakyRegistry(for project: Project, config: RoundConfig? = nil) -> FlakyRegistry {
        let cfg = config ?? roundConfig(for: project)
        let root = evalRoot(for: project)
        EvalScanCache.lock.lock()
        if let hit = EvalScanCache.flaky[root], Date().timeIntervalSince(hit.at) < 60, hit.value.history == cfg.flakyHistory {
            EvalScanCache.lock.unlock()
            return hit.value
        }
        EvalScanCache.lock.unlock()
        let scanned = FlakyRegistry.scan(evalRoot: root, history: cfg.flakyHistory)
        EvalScanCache.lock.lock()
        EvalScanCache.flaky[root] = (Date(), scanned)
        EvalScanCache.lock.unlock()
        return scanned
    }

    public func storedSuiteCosts(for project: Project) -> [String: (calls: [Int], tasks: [Int])] {
        let root = evalRoot(for: project)
        EvalScanCache.lock.lock()
        if let hit = EvalScanCache.costs[root], Date().timeIntervalSince(hit.at) < 120 {
            EvalScanCache.lock.unlock()
            return hit.value
        }
        EvalScanCache.lock.unlock()
        let v = SuiteCost.stored(evalRoot: root)
        EvalScanCache.lock.lock()
        EvalScanCache.costs[root] = (Date(), v)
        EvalScanCache.lock.unlock()
        return v
    }

    public func knownFailures(for project: Project, config: RoundConfig) -> KnownFailureList {
        if !config.knownTestFailures.isEmpty { return KnownFailureList(known: config.knownTestFailures) }
        let state = (try? String(contentsOfFile: (project.repoPath as NSString).appendingPathComponent("docs/evolution/state.md"), encoding: .utf8)) ?? ""
        return KnownFailureList.parse(stateMarkdown: state)
    }

    // MARK: Gates

    /// Comparisons of an item's before/after runs with flaky tasks marked (lead re-measurements, phase `lead`, are not part of them).
    public func comparisons(item: ImprovementItem, project: Project, config: RoundConfig? = nil) -> [SuiteComparison] {
        let all = ((try? db.listMeasurements(itemId: item.id)) ?? []).filter { $0.phase == "before" || $0.phase == "after" }
        return BaseSuiteComparator.compareBySuite(all, flaky: flakyRegistry(for: project, config: config))
    }

    public func gateContext(project: Project, item: ImprovementItem) -> GateContext {
        let config = roundConfig(for: project)
        let ledger = RoundLedger(db: db)
        let head: String? = item.worktreePath.flatMap { FileManager.default.fileExists(atPath: $0) ? GitInspector.headCommit(repoPath: $0) : nil }
        var diffTouchesEval = false
        if let wt = item.worktreePath, FileManager.default.fileExists(atPath: wt), let base = item.baseCommit,
           let diff = try? GitInspector.diffSummary(worktreePath: wt, baseRef: base) {
            diffTouchesEval = diff.changedFiles.contains { f in BriefBuilder.evalPaths.contains { f.hasPrefix($0) } }
        }
        let comps = comparisons(item: item, project: project, config: config)
        let reviews = (try? db.listReviews(itemId: item.id)) ?? []
        let heldOut = config.heldOutSuites.filter { name in comps.contains { $0.suite == name && $0.before != nil && $0.after != nil } }
        var waivers: [String: String] = [:]
        for id in ["verify", "fresh", "own_suite", "regression", "tests", "ratchet", "review", "expect", "guard_prompt_size", "guard_held_out", "guard_criteria_party"] {
            if let r = ledger.waiver(itemId: item.id, checkId: id) { waivers[id] = r }
        }
        return GateContext(
            item: item, config: config, card: try? db.latestResultCard(itemId: item.id), comparisons: comps,
            ownSuites: ledger.planMeta(itemId: item.id)?.ownSuites ?? [], worktreeHead: head,
            tests: ledger.latestEvidence(itemId: item.id, type: "tests"), knownFailures: knownFailures(for: project, config: config),
            ratchet: ledger.latestEvidence(itemId: item.id, type: "ratchet"), reviews: reviews, findings: ledger.findings(itemId: item.id),
            leadRemeasure: ledger.latestEvidence(itemId: item.id, type: "lead_remeasure"), agentClaim: ledger.latestEvidence(itemId: item.id, type: "agent_claim"),
            promptSize: ledger.latestEvidence(itemId: item.id, type: "prompt_size"), criteriaAck: ledger.latestEvidence(itemId: item.id, type: "criteria_ack"),
            diffTouchesEval: diffTouchesEval, waivers: waivers, heldOutMeasured: heldOut,
            expectation: expectationGate(item: item, head: head)
        )
    }

    /// The latest «after» run of the ticket's expectation suite, judged: how many messages met the expectations of the issues
    /// still in the ticket, and which issues are not met yet.
    func expectationGate(item: ImprovementItem, head: String?) -> ExpectationGateInput? {
        guard let spec = Expectations.spec(db: db, itemId: item.id) else { return nil }
        let tests = spec.activeTests
        let suite = Expectations.suiteId(itemId: item.id)
        let after = ((try? db.listMeasurements(itemId: item.id)) ?? []).filter { $0.suite == suite && $0.phase == "after" }.max { $0.recordedAt < $1.recordedAt }
        guard let run = after else { return ExpectationGateInput(total: tests.count, passed: 0, judged: 0, commit: nil, worktreeHead: head) }
        let v = Expectations.verdicts(run: run, spec: spec)
        let marks = tests.map { Expectations.meets($0, spec: spec, verdict: v[Expectations.taskId($0)]) }
        let byIssue = Dictionary(uniqueKeysWithValues: Expectations.issueResults(spec: spec, verdicts: v).map { ($0.number, $0) })
        let several = spec.issues.count > 1
        let unmet: [String] = spec.numberedIssues.compactMap { n in
            guard n.issue.active, !n.issue.expectations.isEmpty, let r = byIssue[n.number], r.total > 0, r.passed < r.total else { return nil }
            return (several ? "V\(n.number) \(n.issue.title)" : "kỳ vọng") + ": \(r.passed)/\(r.total) tin đạt"
        }
        return ExpectationGateInput(total: tests.count, passed: marks.filter { $0 == true }.count, judged: marks.filter { $0 != nil }.count,
                                    commit: run.commit, worktreeHead: head, unmetIssues: unmet)
    }

    public func gateReport(project: Project, item: ImprovementItem) -> GateReport {
        GateEvaluator.evaluate(gateContext(project: project, item: item))
    }

    // MARK: Measurement (every start needs the owner's confirmation of the exact plan)

    public func planMeasurement(
        project: Project, item: ImprovementItem, phase: String, requests: [SuiteRequest], allowUnknownOwnerActivity: Bool = false,
        soulModel: String? = nil, judgeModel: String? = nil
    ) throws -> (plan: MeasurementPlan, spend: MeasurementSpend, commands: [String]) {
        let config = roundConfig(for: project)
        let suites = suiteRegistry(for: project)
        let codePath: String? = phase == "after" ? item.worktreePath : nil
        if phase == "after", codePath == nil || !FileManager.default.fileExists(atPath: codePath!) { throw MeasurementError.noWorktree }
        let commit = GitInspector.headCommit(repoPath: codePath ?? project.repoPath) ?? "-"
        let plan = try MeasurementPlanner.makePlan(
            project: project, item: item, phase: phase, commit: commit, requests: requests, suites: suites,
            ownerIdleSeconds: config.ownerIdleMinutes * 60, stored: storedSuiteCosts(for: project), allowUnknownOwnerActivity: allowUnknownOwnerActivity,
            soulModel: soulModel, judgeModel: judgeModel
        )
        let ledger = RoundLedger(db: db)
        let spend = MeasurementPlanner.spend(plan: plan, ledger: ledger)
        return (plan, spend, MeasurementPlanner.commandLines(plan: plan, suites: suites, codePath: codePath))
    }

    /// The owner's confirmation button: records the permit for exactly this plan and runs it. The runner refuses anything without a permit.
    public func confirmAndRunMeasurement(
        project: Project, item: ImprovementItem, plan: MeasurementPlan,
        probe: OwnerActivityProbe? = nil, executor: MeasurementExecutor = ProcessMeasurementExecutor(),
        onProgress: (@Sendable (MeasurementProgress) -> Void)? = nil, onLogPathReady: (@Sendable (String) -> Void)? = nil
    ) throws -> [BaseSuiteRun] {
        let config = roundConfig(for: project)
        let ledger = RoundLedger(db: db)
        // Only an item that went through the several-items confirmation needs its approval; a single item is approved by its own confirmation below.
        if let meta = ledger.planMeta(itemId: item.id), !meta.batchId.isEmpty, !meta.approvedForMeasurement {
            throw LabDBError.invalidTransition("Mục #\(item.id) chưa được sếp duyệt trong kế hoạch nhiều mục: chưa đo.")
        }
        let permit = try MeasurementPlanner.confirm(plan: plan, ledger: ledger)
        let runner = MeasurementRunner(paths: paths, db: db, config: config, probe: probe ?? MySQLOwnerActivityProbe(paths: paths), executor: executor)
        MeasurementActivity.begin()
        defer { MeasurementActivity.end(); EvalScanCache.invalidate() }
        return try runner.execute(
            project: project, item: item, plan: plan, permit: permit, suites: suiteRegistry(for: project),
            planMeta: ledger.planMeta(itemId: item.id), onProgress: onProgress, onLogPathReady: onLogPathReady
        )
    }

    // MARK: Evidence the gates read

    /// Full test suite of the worktree. Never while a measurement runs or waits for its slot (Q14: no full test run next to an evaluation).
    public func runProjectTests(project: Project, item: ImprovementItem, onLogPathReady: (@Sendable (String) -> Void)? = nil) throws -> EvidenceNote {
        let config = roundConfig(for: project)
        guard !config.testCommand.isEmpty else { throw LabDBError.invalidTransition("Dự án chưa khai lệnh chạy test (round.test_command).") }
        guard let wt = item.worktreePath, FileManager.default.fileExists(atPath: wt) else { throw MeasurementError.noWorktree }
        if MeasurementActivity.isActive || EvalQueue.isBusy(repoPath: project.repoPath) {
            throw MeasurementError.testsNeedQuiet("Đang có lượt đo model thật; chưa chạy bộ test đầy đủ cạnh nó (Q14). Chạy sau khi lượt đo xong.")
        }
        if paths.isStopped { throw MeasurementError.stopped }
        try paths.ensureDirectories()
        let log = paths.logsDir.appendingPathComponent("tests-\(project.id)-item\(item.id)-\(Int(Date().timeIntervalSince1970)).log")
        onLogPathReady?(log.path)
        let command = config.testCommand.replacingOccurrences(of: "{worktree}", with: wt)
        let out = try ProcessRunner.run(executable: "/bin/sh", arguments: ["-c", command], cwd: wt, timeoutSeconds: 1800, liveLogURL: log)
        let commit = GitInspector.headCommit(repoPath: wt) ?? "-"
        return try recordTestOutput(project: project, item: item, output: out.stdout + "\n" + out.stderr, exitCode: out.exitCode, commit: commit)
    }

    /// Reads the test run (from the lab's own run or pasted) and records it for the worktree's current commit. Soul: PHPUnit text,
    /// compared with the failures it already has. Another project: its own tool, pass or fail by the exit code.
    @discardableResult
    public func recordTestOutput(project: Project, item: ImprovementItem, output: String, exitCode: Int32? = nil, commit: String? = nil) throws -> EvidenceNote {
        let config = roundConfig(for: project)
        if !project.hasEvolutionPlugin {
            let head = commit ?? item.worktreePath.flatMap { GitInspector.headCommit(repoPath: $0) } ?? "-"
            let ok = TestOutput.passed(output, exitCode: exitCode)
            let note = EvidenceNote(type: "tests", commit: head, status: ok ? .ok : .fail,
                                    summary: TestOutput.summary(output) + (ok || exitCode == nil ? "" : " (exit \(exitCode ?? 0))"),
                                    details: ok ? [] : TestOutput.failures(output), by: "lab")
            return try RoundLedger(db: db).addEvidence(projectId: project.id, itemId: item.id, note)
        }
        let report = PhpUnitOutputParser.parse(output)
        let known = knownFailures(for: project, config: config)
        let unexpected = known.unexpected(in: report)
        let head = commit ?? item.worktreePath.flatMap { GitInspector.headCommit(repoPath: $0) } ?? "-"
        let note: EvidenceNote
        if !report.finished {
            note = EvidenceNote(type: "tests", commit: head, status: .fail, summary: "PHPUnit không in dòng tổng kết (hỏng, hết bộ nhớ hay bị cắt)\(exitCode.map { ", exit \($0)" } ?? "")", details: [], by: "lab")
        } else if unexpected.isEmpty {
            let covered = report.failed.count
            note = EvidenceNote(type: "tests", commit: head, status: .ok, summary: "\(report.summary) — \(covered) lỗi, tất cả nằm trong danh sách đã biết (\(known.known.count))", details: report.failed, by: "lab")
        } else {
            note = EvidenceNote(type: "tests", commit: head, status: .fail, summary: "\(report.summary) — \(unexpected.count) lỗi MỚI ngoài danh sách đã biết", details: unexpected, by: "lab")
        }
        return try RoundLedger(db: db).addEvidence(projectId: project.id, itemId: item.id, note)
    }

    /// Q29 ratchet: counts keyword-list regex lines in the worktree and compares with the baseline file committed on the default branch.
    @discardableResult
    public func recordRatchet(project: Project, item: ImprovementItem) throws -> EvidenceNote {
        guard let wt = item.worktreePath, FileManager.default.fileExists(atPath: wt) else { throw MeasurementError.noWorktree }
        guard let git = GitInspector.gitBinary() else { throw GitError.binaryNotFound }
        let rel = "tests/Fixtures/keyword-regex-baseline.json"
        let show = try ProcessRunner.run(executable: git, arguments: ["-C", project.repoPath, "show", "\(project.defaultBranch):\(rel)"], timeoutSeconds: 15)
        let head = GitInspector.headCommit(repoPath: wt) ?? "-"
        let ledger = RoundLedger(db: db)
        guard show.exitCode == 0, let baseline = KeywordRatchet.baseline(json: Data(show.stdout.utf8)) else {
            return try ledger.addEvidence(projectId: project.id, itemId: item.id, EvidenceNote(type: "ratchet", commit: head, status: .fail, summary: "Không đọc được \(rel) trên \(project.defaultBranch)", by: "lab"))
        }
        let cmp = KeywordRatchet.compare(baseline: baseline, now: KeywordRatchet.counts(appDir: (wt as NSString).appendingPathComponent("app")))
        let note = cmp.passed
            ? EvidenceNote(type: "ratchet", commit: head, status: .ok, summary: "\(cmp.baselineTotal) → \(cmp.nowTotal) dòng\(cmp.shrank.isEmpty ? "" : " (giảm ở \(cmp.shrank.count) file: hạ baseline trong cùng thay đổi)")", details: cmp.shrank, by: "lab")
            : EvidenceNote(type: "ratchet", commit: head, status: .fail, summary: "\(cmp.baselineTotal) → \(cmp.nowTotal) dòng, TĂNG ở \(cmp.grew.count) file", details: cmp.grew, by: "lab")
        return try ledger.addEvidence(projectId: project.id, itemId: item.id, note)
    }

    /// What the implementing agent says about its own result. Kept apart from the lead's re-measurement (21/11: 93% claimed, 6/9 re-measured).
    @discardableResult
    public func recordAgentClaim(project: Project, item: ImprovementItem, claim: String, by: String) throws -> EvidenceNote {
        try RoundLedger(db: db).addEvidence(projectId: project.id, itemId: item.id, EvidenceNote(type: "agent_claim", commit: item.worktreePath.flatMap { GitInspector.headCommit(repoPath: $0) } ?? "-", status: .info, summary: claim, by: by, isClaim: true))
    }

    /// Turns the lead's own run on `main` (phase `lead`) into the evidence note the gate and the exports read.
    @discardableResult
    public func recordLeadRemeasure(project: Project, item: ImprovementItem, runs: [BaseSuiteRun], smoke: String? = nil) throws -> EvidenceNote {
        let ledger = RoundLedger(db: db)
        let lines = runs.map { r -> String in let (p, t) = GateEvaluator.suiteRate(r); return "`\(r.suite)` \(p)/\(t) (\(EvalResultParser.percent(p, t))) ở \(r.commit)" }
        let summary = (lines + (smoke.map { ["smoke: \($0)"] } ?? [])).joined(separator: "; ")
        // Worse on main than what the agent reported is not a failure of the lab, but it must not read as «ok» either.
        let after = comparisons(item: item, project: project)
        let drops = runs.filter { r in
            guard let a = after.first(where: { $0.suite == r.suite })?.after else { return false }
            let l = GateEvaluator.suiteRate(r), g = GateEvaluator.suiteRate(a)
            return l.1 > 0 && g.1 > 0 && Double(l.0) / Double(l.1) + 0.0001 < Double(g.0) / Double(g.1)
        }
        let status: EvidenceNote.Status = drops.isEmpty ? .ok : .fail
        let extra = drops.isEmpty ? [] : ["thấp hơn số đo “sau” của agent ở: " + drops.map(\.suite).joined(separator: ", ")]
        return try ledger.addEvidence(projectId: project.id, itemId: item.id, EvidenceNote(type: "lead_remeasure", commit: runs.first?.commit ?? "-", status: status, summary: summary, details: extra, by: "lead"))
    }

    // MARK: Main moved on

    /// How many commits the default branch gained since the item branched (other items merged first).
    public func commitsBehindMain(project: Project, item: ImprovementItem) -> Int {
        guard let wt = item.worktreePath, FileManager.default.fileExists(atPath: wt) else { return 0 }
        return GitInspector.commitsBehind(worktreePath: wt, ref: project.defaultBranch)
    }

    /// Sequential merging: after another item merged, bring `main` into this item's worktree, take the new base, and let the freshness
    /// check demand a new measurement («trước» on the new main, «sau» on the merged worktree).
    public func syncWithMain(project: Project, item: ImprovementItem) throws -> String {
        guard let wt = item.worktreePath, FileManager.default.fileExists(atPath: wt) else { throw MeasurementError.noWorktree }
        let newHead = try GitInspector.mergeRefIntoWorktree(worktreePath: wt, ref: project.defaultBranch)
        let base = GitInspector.refCommit(repoPath: project.repoPath, ref: project.defaultBranch)
        try db.transitionItem(id: item.id, to: item.state, actor: "engine", note: "Kéo \(project.defaultBranch) vào worktree (nay ở \(newHead)); đo lại “trước” trên main mới và “sau” trên worktree.", baseCommit: base)
        return newHead
    }

    // MARK: Exports

    public func roundFacts(project: Project, item: ImprovementItem) -> RoundFacts {
        let ledger = RoundLedger(db: db)
        let measurements = (try? db.listMeasurements(itemId: item.id)) ?? []
        let card = try? db.latestResultCard(itemId: item.id)
        let comps = comparisons(item: item, project: project)
        var criteria: [String: Int] = [:]
        for s in suiteRegistry(for: project) where !s.criteriaChanges.isEmpty { criteria[s.id] = s.criteriaChanges.count }
        let spent = ledger.callsSpent(projectId: project.id, itemId: item.id)
        return RoundFacts(
            itemId: item.id, title: item.title, kind: item.kind, branch: item.branch, mergeCommit: item.state == .merged ? card?.mergeCommit : nil,
            comparisons: comps, leadRuns: measurements.filter { $0.phase == "lead" }, ownSuites: ledger.planMeta(itemId: item.id)?.ownSuites ?? [],
            tests: ledger.latestEvidence(itemId: item.id, type: "tests"), ratchet: ledger.latestEvidence(itemId: item.id, type: "ratchet"),
            reviews: (try? db.listReviews(itemId: item.id)) ?? [], findings: ledger.findings(itemId: item.id), callsSpent: spent > 0 ? spent : nil,
            agentClaim: ledger.latestEvidence(itemId: item.id, type: "agent_claim"), leadRemeasure: ledger.latestEvidence(itemId: item.id, type: "lead_remeasure"),
            gate: gateReport(project: project, item: item), criteriaChangeCounts: criteria
        )
    }

    public func exportBundle(project: Project, item: ImprovementItem) -> ExportBundle {
        let facts = roundFacts(project: project, item: item)
        let decisions = SoulEvolutionParser.loadDecisions(repoPath: project.repoPath, defaultBranch: project.defaultBranch)
        let state = (try? String(contentsOfFile: (project.repoPath as NSString).appendingPathComponent("docs/evolution/state.md"), encoding: .utf8)) ?? ""
        let levels = (try? String(contentsOfFile: (project.repoPath as NSString).appendingPathComponent("docs/evolution/levels.md"), encoding: .utf8)) ?? ""
        let gates = SoulEvolutionParser.parseLevelsMarkdown(levels).level3Gates
        return RoundExports.bundle(facts, existingDecisions: decisions, currentState: state, gates: gates, suiteToGate: ["base-suite-v1": "Bộ 20 việc", "memory-proposal-suite-v1": "Ký ức động"])
    }

    // MARK: Review

    /// The review of step 5: `agy` with the owner's exact command line and a saved diff file; findings are parsed into a list
    /// the owner or lead dispositions. A reviewer on another provider goes through the generic adapter with the same brief.
    public func runReviewRound(
        project: Project, item: ImprovementItem, plan: PlanRecord?, card: ResultCard,
        reviewerProvider: WorkerProvider, reviewerModel: String, reviewerEffort: String? = nil,
        onLogPathReady: ((String) -> Void)? = nil
    ) throws -> (review: ReviewRecord, findings: [ReviewFinding]) {
        guard item.state == .resultReady else { throw LabDBError.invalidTransition("Chỉ review được khi mục ở trạng thái result_ready.") }
        guard let wt = item.worktreePath, FileManager.default.fileExists(atPath: wt) else { throw LabDBError.invalidTransition("Mục chưa có worktree để review.") }
        if let impl = try db.lastImplementer(itemId: item.id), impl.provider == reviewerProvider.rawValue, impl.model == reviewerModel {
            throw LabDBError.invalidTransition("Người review phải khác model với người code\(project.hasEvolutionPlugin ? " (N4)" : ""): cả hai đang là \(impl.provider)/\(impl.model).")
        }
        if paths.isStopped { throw WorkerError.stoppedByOwner }
        try WorkerAdapter.checkDataPolicy(project: project, provider: reviewerProvider, model: reviewerModel, db: db)

        // The diff is regenerated from the worktree now: after a fix the card's patch is older than the code.
        let diff = try GitInspector.diffSummary(worktreePath: wt, baseRef: item.baseCommit ?? project.defaultBranch)
        let diffFile = try ReviewAdapter.writeDiffFile(worktreePath: wt, patch: diff.patch, itemId: item.id, subRound: item.subRound)
        let comps = comparisons(item: item, project: project)
        let ledger = RoundLedger(db: db)
        // The points this round was asked to fix: the reviewer judges each one before raising new ones (owner 04/12/2026).
        let earlier = RoundHistory.pointsFor(round: item.subRound, reviews: (try? db.listReviews(itemId: item.id)) ?? [],
                                             findings: ledger.findings(itemId: item.id))?.points ?? []
        var instruction = Self.reviewInstruction(card: card, patch: "", comparisons: comps, diffFile: diffFile, diffBytes: diff.patch.utf8.count,
                                                 testEvidence: testEvidenceText(project: project, item: item, head: GitInspector.headCommit(repoPath: wt)),
                                                 soul: project.hasEvolutionPlugin)
        let priorEnd = ((try? db.listReviews(itemId: item.id)) ?? []).last { $0.subRound < item.subRound && !$0.commit.isEmpty && $0.commit != "-" }?.commit
        let recheck = RoundHistory.recheckInstruction(earlier, since: priorEnd, all: ledger.findings(itemId: item.id))
        if !recheck.isEmpty { instruction = recheck + "\n\n" + instruction }
        let built = try BriefBuilder.buildAndWritePacket(paths: paths, project: project, item: item, role: .review, evidence: try db.listEvidence(itemId: item.id), previousPlanText: plan?.cardText, extraInstruction: instruction)
        let commit = GitInspector.headCommit(repoPath: wt) ?? "-"

        var text = ""
        if reviewerProvider == .agy {
            let exe = WorkerAdapter.binaryPath(for: .agy)
            guard FileManager.default.isExecutableFile(atPath: exe) else { throw WorkerError.binaryNotFound(exe) }
            try paths.ensureDirectories()
            let log = paths.logsDir.appendingPathComponent("job-\(project.id)-item\(item.id)-review-\(Int(Date().timeIntervalSince1970)).log")
            onLogPathReady?(log.path)
            let out = try ProcessRunner.run(
                executable: exe, arguments: ReviewAdapter.invocation(model: reviewerModel, prompt: built.content), cwd: wt,
                timeoutSeconds: Double(ReviewAdapter.defaultTimeoutSeconds + 120), liveLogURL: log
            )
            text = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            let ok = out.exitCode == 0 && ReviewAdapter.looksLikeReview(text)
            try? db.recordJob(projectId: project.id, itemId: item.id, kind: "review", state: ok ? "succeeded" : "failed", provider: "agy", model: reviewerModel, effort: nil, cwd: wt, logPath: log.path, exitCode: Int(out.exitCode), tokensIn: 0, tokensOut: 0, durationMs: out.durationMs)
            guard ok else { throw WorkerError.executionFailed("Review thất bại (exit \(out.exitCode)): \(String(text.prefix(160))). Xem log: \(log.path)") }
        } else {
            let res = try WorkerAdapter.run(paths: paths, db: db, project: project, item: item, role: .review, provider: reviewerProvider, model: reviewerModel, effort: reviewerEffort, brief: built.content, cwd: wt, onLogPathReady: onLogPathReady)
            guard res.ok, !res.text.isEmpty else { throw WorkerError.executionFailed("Review thất bại (exit \(res.exitCode), xem log: \(res.logPath))") }
            text = res.text
        }
        let review = try db.saveReview(projectId: project.id, itemId: item.id, subRound: item.subRound, provider: reviewerProvider.rawValue, model: reviewerModel, commit: commit, verdict: ReviewAdapter.verdict(text), text: text)
        let findings = ReviewAdapter.parseFindings(text, reviewId: review.id)
        EnvRuleStore(paths: paths).addProposals(EnvRules.parseProposals(text),
                                                source: "\(project.id) #\(item.id) vòng \(item.subRound + 1) · người review", author: reviewerModel)
        try ledger.saveFindings(projectId: project.id, itemId: item.id, findings)
        let checks = RoundHistory.parseChecks(text, known: Set(earlier.map(\.id)))
        RoundHistory.saveJudgments(db: db, projectId: project.id, itemId: item.id, reviewId: review.id, subRound: item.subRound, checks)
        for c in checks where c.status == .fixed {
            try? ledger.setDisposition(projectId: project.id, itemId: item.id, findingId: c.findingId, .fixed,
                                       reason: "Người review vòng \(item.subRound + 1) chấm: đã sửa\(c.note.isEmpty ? "" : " — \(c.note)")")
        }
        // «NÊN: có thể bỏ qua» starts as left aside, with the reviewer's word as the reason; the owner can bring it back («Sửa»).
        // «PHẠM VI: ngoài» starts as left aside too: it is a ticket of its own, not a reason for another round of this one.
        for f in findings where f.skippable || f.outOfScope {
            try? ledger.setDisposition(projectId: project.id, itemId: item.id, findingId: f.id, .rejected,
                                       reason: f.outOfScope ? Self.outOfScopeReason : "Người review khuyên có thể bỏ qua.")
        }
        return (review, ledger.findings(itemId: item.id).filter { $0.reviewId == review.id })
    }

    /// The review points round `sub` was asked to fix (empty for round 1, or when no point was kept).
    func roundPointIds(itemId: Int64, sub: Int) -> [String] {
        RoundHistory.pointsFor(round: sub, reviews: (try? db.listReviews(itemId: itemId)) ?? [],
                               findings: RoundLedger(db: db).findings(itemId: itemId))?.points.map(\.id) ?? []
    }

    /// Timeline line of «Duyệt làm vòng tiếp»: «Vòng 5 — sửa 4 ý của review vòng 4 (10#1, 10#2, 10#3, 10#4), bỏ qua 1 · sếp dặn thêm».
    /// The brief itself is long and was cut mid-sentence when it stood in the timeline.
    func reworkNote(itemId: Int64, round sub: Int, feedback: String) -> String {
        var note = "Vòng \(sub + 1) — "
        if let r = ((try? db.listReviews(itemId: itemId)) ?? []).last {
            let all = RoundLedger(db: db).findings(itemId: itemId).filter { $0.reviewId == r.id }
            let kept = all.filter { $0.disposition == .open }
            let skipped = all.filter { $0.disposition == .rejected }.count
            note += kept.isEmpty
                ? "code lại sau review vòng \(r.subRound + 1)"
                : "sửa \(kept.count) ý của review vòng \(r.subRound + 1) (\(kept.map(\.id).joined(separator: ", ")))"
            if skipped > 0 { note += ", bỏ qua \(skipped)" }
        } else {
            note += "code lại theo ý sếp"
        }
        if feedback.contains("Ý của sếp:") { note += " · sếp dặn thêm" }
        return note
    }

    /// What the lab measured on the worktree, for the reviewer: the test run and the expectation re-test, with their commit.
    /// A project without a test command of its own gets no line here: its build and test commands are in the result card.
    func testEvidenceText(project: Project, item: ImprovementItem, head: String?) -> String {
        var lines: [String] = []
        let ledger = RoundLedger(db: db)
        let config = roundConfig(for: project)
        let label = RoundConfig.testLabel(project: project, command: config.testCommand)
        if let t = ledger.latestEvidence(itemId: item.id, type: "tests") {
            let stale = head.map { !GateEvaluator.sameCommit(t.commit, $0) } ?? false
            lines.append("- \(label) ở \(t.commit)\(stale ? " (mã đã đổi sau lần chạy này)" : ""): \(t.summary)")
            lines += t.details.prefix(8).map { "  - \($0)" }
        } else if project.hasEvolutionPlugin || !config.testCommand.isEmpty {
            lines.append("- \(label): chưa chạy trên worktree.")
        }
        if let e = expectationGate(item: item, head: head), e.total > 0 {
            if e.commit == nil {
                lines.append("- Kỳ vọng trên tin nhắn thật: chưa test bản sau sửa (\(e.total) tin).")
            } else {
                lines.append("- Kỳ vọng trên tin nhắn thật ở \(e.commit ?? "-"): \(e.passed)/\(e.total) tin đạt\(e.unmetIssues.isEmpty ? "" : "; chưa đạt: " + e.unmetIssues.joined(separator: "; ")).")
            }
        }
        return lines.joined(separator: "\n")
    }
}
