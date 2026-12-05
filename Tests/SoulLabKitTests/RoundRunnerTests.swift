import Foundation
import Testing
@testable import SoulLabKit

@Suite("Round: measurement runner, owner first, budget, permit")
struct RoundRunnerTests {
    struct Rig {
        let box: Sandbox
        let repo: String
        let paths: LabPaths
        let db: LabDatabase
        let project: Project
        var item: ImprovementItem
        let suites: [SuiteInfo]
        let script: FakeEvalScript
        let config: RoundConfig

        var baseIds: [String] { suites.first { $0.id == "base-suite-v1" }!.taskIds }
    }

    static func rig(phase: String = "before", config: RoundConfig = .soulCoreDefault) throws -> Rig {
        let box = Sandbox()
        let repo = box.makeRepo()
        let paths = box.paths
        try paths.ensureDirectories()
        let db = try LabDatabase(path: ":memory:")
        let project = Project(id: "soulcore", name: "SoulCore", repoPath: repo, plugins: ["evolution"])
        try db.upsertProject(project)
        var item = try db.createItem(projectId: "soulcore", title: "Sửa X", summary: "", kind: .fix)
        if phase == "after" {
            let wt = box.root.appendingPathComponent("wt").path
            box.git(repo, ["worktree", "add", "-q", wt, "-b", "lab/item-1-x"])
            try db.transitionItem(id: item.id, to: .planning, actor: "owner")
            try db.transitionItem(id: item.id, to: .planReady, actor: "engine")
            try db.transitionItem(id: item.id, to: .planApproved, actor: "owner")
            try db.transitionItem(id: item.id, to: .working, actor: "engine", branch: "lab/item-1-x", worktreePath: wt, baseCommit: GitInspector.headCommit(repoPath: repo))
            item = try db.getItem(id: item.id)
        }
        let suites = SuiteRegistry.load(repoPath: repo)
        let script = FakeEvalScript(outRoot: box.root.appendingPathComponent("out"), suites: [
            "default": suites.first { $0.id == "base-suite-v1" }!.taskIds,
            "intent-suite-v1.json": suites.first { $0.id == "intent-suite-v1" }!.taskIds,
            "memory-proposal-suite-v1.json": suites.first { $0.id == "memory-proposal-suite-v1" }!.taskIds,
        ])
        return Rig(box: box, repo: repo, paths: paths, db: db, project: project, item: item, suites: suites, script: script, config: config)
    }

    static func runner(_ r: Rig, probe: OwnerActivityProbe, sleeper: SleepCounter = SleepCounter(), queueBusy: @escaping @Sendable (String) -> Bool = { _ in false }, config: RoundConfig? = nil) -> MeasurementRunner {
        MeasurementRunner(paths: r.paths, db: r.db, config: config ?? r.config, probe: probe, executor: r.script, sleep: { sleeper.add($0) }, queueBusy: queueBusy, pollSeconds: 30, maxWaitSeconds: 3600)
    }

    static func plan(_ r: Rig, phase: String = "before", _ requests: [SuiteRequest], allowUnknown: Bool = false) throws -> MeasurementPlan {
        try MeasurementPlanner.makePlan(
            project: r.project, item: r.item, phase: phase, commit: GitInspector.headCommit(repoPath: phase == "after" ? r.item.worktreePath! : r.repo) ?? "-",
            requests: requests, suites: r.suites, allowUnknownOwnerActivity: allowUnknown
        )
    }

    @Test("A measurement cannot start without the owner's permit, and a permit works once, for exactly its plan")
    func permitRequired() throws {
        let r = try Self.rig()
        let plan = try Self.plan(r, [SuiteRequest(suiteId: "base-suite-v1")])
        let runner = Self.runner(r, probe: FakeOwnerProbe([.seconds(5000)]))
        let forged = MeasurementPermit(planHash: plan.planHash, nonce: "forged")
        #expect(throws: MeasurementError.self) { try runner.execute(project: r.project, item: r.item, plan: plan, permit: forged, suites: r.suites) }
        #expect(r.script.calls.isEmpty)

        let permit = try MeasurementPlanner.confirm(plan: plan, ledger: RoundLedger(db: r.db))
        let runs = try runner.execute(project: r.project, item: r.item, plan: plan, permit: permit, suites: r.suites)
        #expect(runs.count == 1)
        #expect(r.script.calls.count == 2)          // 20 tasks = chunks of 12 + 8: the owner's chat is checked between them
        #expect(throws: MeasurementError.self) { try runner.execute(project: r.project, item: r.item, plan: plan, permit: permit, suites: r.suites) }

        // A permit for another plan does not open this one.
        let other = try Self.plan(r, [SuiteRequest(suiteId: "base-suite-v1", repeatCount: 2)])
        let otherPermit = try MeasurementPlanner.confirm(plan: other, ledger: RoundLedger(db: r.db))
        #expect(throws: MeasurementError.self) { try runner.execute(project: r.project, item: r.item, plan: plan, permit: otherPermit, suites: r.suites) }
    }

    @Test("Chunks are merged into one stored measurement with repeats, calls and flaky outcomes")
    func chunksMerge() throws {
        let r = try Self.rig()
        r.script.failing = ["DOC-PACK-CLIENT"]
        let id = r.baseIds[0]
        r.script.failOnSecondRepeat = [id]
        let plan = try Self.plan(r, [SuiteRequest(suiteId: "base-suite-v1", repeatCount: 2)])
        #expect(plan.chunks.map(\.taskIds.count) == [12, 8])
        let permit = try MeasurementPlanner.confirm(plan: plan, ledger: RoundLedger(db: r.db))
        let log = ProgressLog()
        let runs = try Self.runner(r, probe: FakeOwnerProbe([.seconds(5000)])).execute(project: r.project, item: r.item, plan: plan, permit: permit, suites: r.suites, onProgress: { log.add($0) })
        let run = try #require(runs.first)
        let d = try #require(run.detail)
        #expect(d.taskOrder.count == 20)
        #expect(d.repeats == 2)
        #expect(d.trials[id]?.outcomes == [.pass, .fail])
        #expect(d.trials[id]?.isMixed == true)
        #expect(d.modelCalls == 20 * 2 * 2)     // 2 calls × 20 tasks × 2 repeats
        #expect(d.trialLine == "39/40")
        #expect(run.perCase[id] == false)
        #expect(run.commit == GitInspector.headCommit(repoPath: r.repo))
        #expect(try r.db.listMeasurements(itemId: r.item.id).count == 1)
        #expect(try r.db.listMeasurements(itemId: r.item.id)[0].detail?.totalCalls == 80)
        #expect(log.events.contains(.finished))
        // Real call counts are in the ledger, per item and per day.
        let ledger = RoundLedger(db: r.db)
        #expect(ledger.callsSpent(projectId: "soulcore", itemId: r.item.id) == 80)
        #expect(ledger.callsSpentToday(projectId: "soulcore") == 80)
        // The first call carries the right flags; intent-style limits never appear here.
        let first = try #require(r.script.calls.first)
        #expect(first.arguments.contains("--judge=off"))
        #expect(first.arguments.contains("--repeat=2"))
        #expect(first.arguments.contains { $0.hasPrefix("--only=") })
        #expect(first.env["SOUL_EVAL_WAIT_MIN"] == "30")
    }

    @Test("Owner first: a recent chat turn makes the runner wait, with progress; it never starts on an unreadable database")
    func ownerFirst() throws {
        // 30 s ago, then 400 s, then 700 s: busy twice, then quiet for the required 600 s.
        let r = try Self.rig()
        let sleeps = SleepCounter()
        let log = ProgressLog()
        let plan = try Self.plan(r, [SuiteRequest(suiteId: "base-suite-v1", taskIds: Array(r.baseIds.prefix(3)))])
        let permit = try MeasurementPlanner.confirm(plan: plan, ledger: RoundLedger(db: r.db))
        let probe = FakeOwnerProbe([.seconds(30), .seconds(400), .seconds(700)])
        _ = try Self.runner(r, probe: probe, sleeper: sleeps).execute(project: r.project, item: r.item, plan: plan, permit: permit, suites: r.suites, onProgress: { log.add($0) })
        #expect(sleeps.count == 2)
        #expect(log.events.filter { if case .waitingOwner = $0 { return true } else { return false } }.count == 2)
        #expect(r.script.calls.count == 1)

        // Unknown (no read-only account): refuse, never guess “idle”.
        let r2 = try Self.rig()
        let plan2 = try Self.plan(r2, [SuiteRequest(suiteId: "base-suite-v1", taskIds: Array(r2.baseIds.prefix(3)))])
        let permit2 = try MeasurementPlanner.confirm(plan: plan2, ledger: RoundLedger(db: r2.db))
        let bad = FakeOwnerProbe([.fail("Chưa có tài khoản chỉ đọc")])
        #expect(throws: MeasurementError.self) { try Self.runner(r2, probe: bad).execute(project: r2.project, item: r2.item, plan: plan2, permit: permit2, suites: r2.suites) }
        #expect(r2.script.calls.isEmpty)

        // The owner can state he is not chatting; that choice is part of the plan (and its hash) he confirmed.
        let plan3 = try Self.plan(r2, [SuiteRequest(suiteId: "base-suite-v1", taskIds: Array(r2.baseIds.prefix(3)))], allowUnknown: true)
        #expect(plan3.planHash != plan2.planHash)
        let permit3 = try MeasurementPlanner.confirm(plan: plan3, ledger: RoundLedger(db: r2.db))
        _ = try Self.runner(r2, probe: bad).execute(project: r2.project, item: r2.item, plan: plan3, permit: permit3, suites: r2.suites)
        #expect(r2.script.calls.count == 1)

        // OwnerFirst on its own: no turn at all counts as quiet, a 9-minute-old turn does not.
        #expect(OwnerFirst.evaluate(probe: FakeOwnerProbe([.seconds(nil)]), requiredIdleSeconds: 600) == .idle(sinceSeconds: nil))
        #expect(OwnerFirst.evaluate(probe: FakeOwnerProbe([.seconds(540)]), requiredIdleSeconds: 600) == .busy(waitSeconds: 60))
    }

    @Test("The real probe without a read-only account says “unknown” (never idle), and names what is missing")
    func realProbeWithoutAccount() {
        let box = Sandbox()
        let state = OwnerFirst.evaluate(probe: MySQLOwnerActivityProbe(paths: box.paths), requiredIdleSeconds: 600)
        guard case .unknown(let reason) = state else { Issue.record("expected unknown, got \(state)"); return }
        #expect(reason.contains("mysql-ro.cnf"))
    }

    @Test("The machine-wide queue: the runner waits while another measurement holds the slot")
    func queue() throws {
        let r = try Self.rig()
        let plan = try Self.plan(r, [SuiteRequest(suiteId: "base-suite-v1", taskIds: Array(r.baseIds.prefix(2)))])
        let permit = try MeasurementPlanner.confirm(plan: plan, ledger: RoundLedger(db: r.db))
        let sleeps = SleepCounter()
        let tries = Counter()
        let log = ProgressLog()
        _ = try Self.runner(r, probe: FakeOwnerProbe([.seconds(9999)]), sleeper: sleeps, queueBusy: { _ in tries.next() < 3 }).execute(project: r.project, item: r.item, plan: plan, permit: permit, suites: r.suites, onProgress: { log.add($0) })
        #expect(sleeps.count == 3)
        #expect(log.events.filter { if case .waitingQueue = $0 { return true } else { return false } }.count == 3)
        #expect(r.script.calls.count == 1)

        // The real slot check: a lock directory with a live pid is busy, a dead pid is not.
        let main = Sandbox()
        let lock = main.root.appendingPathComponent("storage/app/private/eval/.eval-lock", isDirectory: true)
        try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: true)
        try "\(ProcessInfo.processInfo.processIdentifier)\n".write(to: lock.appendingPathComponent("pid"), atomically: true, encoding: .utf8)
        #expect(EvalQueue.isBusy(repoPath: main.root.path))
        try "999999\n".write(to: lock.appendingPathComponent("pid"), atomically: true, encoding: .utf8)
        #expect(!EvalQueue.isBusy(repoPath: main.root.path))
    }

    @Test("No caps (owner 01/12/2026): a plan runs whatever its size; spent calls are recorded and shown; result files are archived")
    func noCaps() throws {
        let r = try Self.rig()
        let plan = try Self.plan(r, [SuiteRequest(suiteId: "base-suite-v1", repeatCount: 3)])
        let before = MeasurementPlanner.spend(plan: plan, ledger: RoundLedger(db: r.db))
        #expect(before.itemSpent == 0 && before.planned == plan.estimatedCalls)
        #expect(before.message.contains("Kế hoạch dùng khoảng"))
        let permit = try MeasurementPlanner.confirm(plan: plan, ledger: RoundLedger(db: r.db))
        let runs = try Self.runner(r, probe: FakeOwnerProbe([.seconds(9999)])).execute(project: r.project, item: r.item, plan: plan, permit: permit, suites: r.suites)
        #expect(runs.count == 1)
        let after = MeasurementPlanner.spend(plan: plan, ledger: RoundLedger(db: r.db))
        #expect(after.itemSpent == 120)   // 2 calls × 20 tasks × 3 repeats
        // Every measured result.json is kept with its item and phase (tab “So sánh”).
        let archived = try FileManager.default.contentsOfDirectory(atPath: r.paths.resultsArchiveDir.appendingPathComponent("soulcore").path)
        #expect(!archived.isEmpty)
        #expect(archived.allSatisfy { $0.hasPrefix("item\(r.item.id)-before-") })
    }

    @Test("Unmeasured tasks (provider error) are retried once; a still-unmeasured task stays unmeasured, never “failed”")
    func providerErrorRetry() throws {
        let r = try Self.rig()
        let victim = r.baseIds[1]
        r.script.providerError = [victim]
        let plan = try Self.plan(r, [SuiteRequest(suiteId: "base-suite-v1", taskIds: Array(r.baseIds.prefix(4)))])
        let permit = try MeasurementPlanner.confirm(plan: plan, ledger: RoundLedger(db: r.db))
        let log = ProgressLog()
        let run = try #require(try Self.runner(r, probe: FakeOwnerProbe([.seconds(9999)])).execute(project: r.project, item: r.item, plan: plan, permit: permit, suites: r.suites, onProgress: { log.add($0) }).first)
        #expect(log.events.contains(.retryingUnmeasured(tasks: [victim])))
        #expect(r.script.calls.count == 2)
        #expect(run.perCase[victim] == nil)
        #expect(run.detail?.trials[victim]?.isMeasured == false)
        #expect(run.total == 3)
    }

    @Test("A cut-off run (no completed mark) is never stored; STOP prevents the first call")
    func cutOffAndStop() throws {
        let r = try Self.rig()
        r.script.finished = false
        let plan = try Self.plan(r, [SuiteRequest(suiteId: "base-suite-v1", taskIds: Array(r.baseIds.prefix(2)))])
        let permit = try MeasurementPlanner.confirm(plan: plan, ledger: RoundLedger(db: r.db))
        #expect(throws: MeasurementError.self) { try Self.runner(r, probe: FakeOwnerProbe([.seconds(9999)])).execute(project: r.project, item: r.item, plan: plan, permit: permit, suites: r.suites) }
        #expect(try r.db.listMeasurements(itemId: r.item.id).isEmpty)
        // The calls it spent are still counted: a cut run is not free.
        #expect(RoundLedger(db: r.db).callsSpent(projectId: "soulcore", itemId: r.item.id) > 0)

        let r2 = try Self.rig()
        try r2.paths.setStopFlag(true)
        let plan2 = try Self.plan(r2, [SuiteRequest(suiteId: "base-suite-v1", taskIds: Array(r2.baseIds.prefix(2)))])
        let permit2 = try MeasurementPlanner.confirm(plan: plan2, ledger: RoundLedger(db: r2.db))
        #expect(throws: MeasurementError.self) { try Self.runner(r2, probe: FakeOwnerProbe([.seconds(9999)])).execute(project: r2.project, item: r2.item, plan: plan2, permit: permit2, suites: r2.suites) }
        #expect(r2.script.calls.isEmpty)
    }

    @Test("A plan that stopped halfway resumes: chunks already measured for the same plan are not paid twice")
    func resume() throws {
        let r = try Self.rig()
        let plan = try Self.plan(r, [SuiteRequest(suiteId: "base-suite-v1")])
        let ledger = RoundLedger(db: r.db)
        // First attempt: the second chunk's call finds the owner busy beyond the wait limit.
        let p1 = try MeasurementPlanner.confirm(plan: plan, ledger: ledger)
        let probe = FakeOwnerProbe([.seconds(9999), .seconds(10)])   // idle for chunk 1, then busy forever
        let short = MeasurementRunner(paths: r.paths, db: r.db, config: r.config, probe: probe, executor: r.script, sleep: { _ in }, queueBusy: { _ in false }, pollSeconds: 30, maxWaitSeconds: 60)
        #expect(throws: MeasurementError.self) { try short.execute(project: r.project, item: r.item, plan: plan, permit: p1, suites: r.suites) }
        #expect(r.script.calls.count == 1)
        // Second attempt with a fresh confirmation: only the missing chunk runs.
        let p2 = try MeasurementPlanner.confirm(plan: plan, ledger: ledger)
        let runs = try Self.runner(r, probe: FakeOwnerProbe([.seconds(9999)])).execute(project: r.project, item: r.item, plan: plan, permit: p2, suites: r.suites)
        #expect(r.script.calls.count == 2)
        #expect(runs.first?.detail?.taskOrder.count == 20)
    }

    @Test("After-phase runs the worktree: code flag appended, commit is the worktree's; command lines for the confirmation screen")
    func afterPhaseAndCommandLines() throws {
        let r = try Self.rig(phase: "after")
        let intent = try #require(r.suites.first { $0.id == "intent-suite-v1" })
        let plan = try Self.plan(r, phase: "after", [SuiteRequest(suiteId: "base-suite-v1", taskIds: Array(r.baseIds.prefix(2))), SuiteRequest(suiteId: "intent-suite-v1", taskIds: Array(intent.taskIds.prefix(2)))])
        let lines = MeasurementPlanner.commandLines(plan: plan, suites: r.suites, codePath: r.item.worktreePath)
        #expect(lines.count == 2)
        #expect(lines[0].contains("scripts/eval/base-suite.sh") && lines[0].contains("--worktree=\(r.item.worktreePath!)"))
        #expect(lines[1].contains("scripts/eval/intent-suite.sh") && lines[1].contains("--app=\(r.item.worktreePath!)"))
        #expect(!lines[1].contains("--minutes"))
        #expect(lines[1].contains("EVAL_MINUTES="))

        let permit = try MeasurementPlanner.confirm(plan: plan, ledger: RoundLedger(db: r.db))
        let runs = try Self.runner(r, probe: FakeOwnerProbe([.seconds(9999)])).execute(project: r.project, item: r.item, plan: plan, permit: permit, suites: r.suites)
        #expect(runs.count == 2)
        #expect(r.script.calls[0].arguments.contains("--worktree=\(r.item.worktreePath!)"))
        #expect(r.script.calls[1].arguments.contains("--app=\(r.item.worktreePath!)"))
        #expect(runs[0].commit == GitInspector.headCommit(repoPath: r.item.worktreePath!))
        #expect(runs.allSatisfy { $0.phase == "after" })
        // The plan was built for the worktree's commit; if the worktree moves, the plan is refused.
        r.box.commit(r.item.worktreePath!, file: "app/B.php", text: "<?php // b\n", message: "work")
        let permit2 = try MeasurementPlanner.confirm(plan: plan, ledger: RoundLedger(db: r.db))
        #expect(throws: MeasurementError.self) { try Self.runner(r, probe: FakeOwnerProbe([.seconds(9999)])).execute(project: r.project, item: r.item, plan: plan, permit: permit2, suites: r.suites) }
    }

    @Test("Plan validation: unknown suite and unknown task ids are refused")
    func planValidation() throws {
        let r = try Self.rig()
        #expect(throws: MeasurementError.self) { try Self.plan(r, [SuiteRequest(suiteId: "nope-v1")]) }
        #expect(throws: MeasurementError.self) { try Self.plan(r, [SuiteRequest(suiteId: "base-suite-v1", taskIds: ["NOT-A-TASK"])]) }
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func next() -> Int { lock.lock(); defer { lock.unlock() }; n += 1; return n - 1 }
}
