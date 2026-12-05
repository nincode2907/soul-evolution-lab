import Foundation
import Testing
@testable import SoulLabKit

@Suite("Round: engine with real git repos (temp dir, no model)")
struct RoundEngineTests {
    struct World {
        let box: Sandbox
        let repo: String
        let db: LabDatabase
        let engine: ImprovementEngine
        let project: Project
        var item: ImprovementItem
        let worktree: String
    }

    static func world(evolution: Bool, branchOnMain: Bool = true) throws -> World {
        let box = Sandbox()
        let repo = box.makeRepo(files: ["docs/evolution/state.md": Fx.text("state-excerpt.md"), "tests/Fixtures/keyword-regex-baseline.json": Fx.text("keyword-regex-baseline.json")])
        let db = try LabDatabase(path: ":memory:")
        let project = Project(id: evolution ? "soulcore" : "plain", name: "P", repoPath: repo, plugins: evolution ? ["evolution"] : [])
        try db.upsertProject(project)
        var item = try db.createItem(projectId: project.id, title: "Sửa X", summary: "", kind: .fix, baseCommit: GitInspector.headCommit(repoPath: repo))
        let wt = box.root.appendingPathComponent("wt-\(item.id)").path
        box.git(repo, ["worktree", "add", "-q", wt, "-b", "lab/item-\(item.id)-x"])
        box.git(wt, ["config", "user.name", "Lab Test"])
        box.git(wt, ["config", "user.email", "lab@example.invalid"])
        box.commit(wt, file: "app/Fix.php", text: "<?php // fix\n", message: "fix")
        for (state, actor) in [(ItemState.planning, "owner"), (.planReady, "engine"), (.planApproved, "owner"), (.working, "engine"), (.measuring, "engine"), (.resultReady, "engine")] {
            try db.transitionItem(id: item.id, to: state, actor: actor, branch: "lab/item-\(item.id)-x", worktreePath: wt, baseCommit: GitInspector.headCommit(repoPath: repo))
        }
        item = try db.getItem(id: item.id)
        let diff = try GitInspector.diffSummary(worktreePath: wt, baseRef: item.baseCommit!)
        let patch = box.root.appendingPathComponent("p.patch")
        try diff.patch.write(to: patch, atomically: true, encoding: .utf8)
        _ = try db.saveResultCard(projectId: project.id, itemId: item.id, diffStat: diff.stat, patchPath: patch.path, verifySummary: "php-lint: ĐẠT", verdict: "offer", reasons: "")
        return World(box: box, repo: repo, db: db, engine: ImprovementEngine(paths: box.paths, db: db), project: project, item: item, worktree: wt)
    }

    @Test("Merge is locked by the gates in the core: a project with suites cannot merge on a green php-lint alone")
    func mergeLockedByGates() throws {
        let w = try Self.world(evolution: true)
        let card = try #require(try w.db.latestResultCard(itemId: w.item.id))
        let blockers = w.engine.mergeBlockers(item: w.item)
        #expect(!blockers.isEmpty)
        #expect(blockers.contains { $0.contains("Bộ riêng của mục") })
        #expect(blockers.contains { $0.contains("Bộ hồi quy") })
        #expect(blockers.contains { $0.contains("Review độc lập") })
        #expect(blockers.contains { $0.contains("Test chỉ trượt lỗi đã biết") })
        #expect(throws: LabDBError.self) { try w.engine.mergeItem(project: w.project, item: w.item, card: card) }
        #expect(w.box.git(w.repo, ["log", "--oneline", "-1", "main"]).contains("base"))   // nothing merged
        // The lead's re-measurement is post-merge: it is not in the blockers.
        #expect(!blockers.contains { $0.contains("Lead đo lại") })
    }

    @Test("Merge into the default branch only; message carries the before → after numbers; worktree and branch are removed")
    func mergeCarriesNumbers() throws {
        let w = try Self.world(evolution: false)
        let card = try #require(try w.db.latestResultCard(itemId: w.item.id))
        // The repo is not on its default branch: refuse.
        w.box.git(w.repo, ["checkout", "-q", "-b", "elsewhere"])
        #expect(throws: GitError.self) { try w.engine.mergeItem(project: w.project, item: w.item, card: card) }
        w.box.git(w.repo, ["checkout", "-q", "main"])

        // One measured pair recorded for the item, so the commit message has numbers.
        let before = RoundGateTests.run("before", "base-suite-v1", GitInspector.headCommit(repoPath: w.repo)!, ["A": [.fail], "B": [.pass]])
        let after = RoundGateTests.run("after", "base-suite-v1", GitInspector.headCommit(repoPath: w.worktree)!, ["A": [.pass], "B": [.pass]])
        try w.db.saveMeasurement(projectId: w.project.id, itemId: w.item.id, run: before)
        try w.db.saveMeasurement(projectId: w.project.id, itemId: w.item.id, run: after)

        let commit = try w.engine.mergeItem(project: w.project, item: w.item, card: card)
        #expect(!commit.isEmpty)
        let message = w.box.git(w.repo, ["log", "-1", "--format=%B", "main"])
        #expect(message.hasPrefix("Merge Sửa X"))
        #expect(message.contains("base-suite-v1 1/2 (50%) -> 2/2 (100%)"))
        #expect(FileManager.default.fileExists(atPath: w.repo + "/app/Fix.php"))
        #expect(!FileManager.default.fileExists(atPath: w.worktree))
        #expect(try w.db.getItem(id: w.item.id).state == .merged)
        #expect(try w.db.latestResultCard(itemId: w.item.id)?.mergeCommit == commit)
        // Exports now know the merge commit.
        let facts = w.engine.roundFacts(project: w.project, item: try w.db.getItem(id: w.item.id))
        #expect(facts.mergeCommit == commit)
    }

    @Test("Sequential merging: when main moved on, the item sees it, syncs, and its base becomes the new main (measurements go stale)")
    func syncWithMain() throws {
        let w = try Self.world(evolution: false)
        #expect(w.engine.commitsBehindMain(project: w.project, item: w.item) == 0)
        w.box.commit(w.repo, file: "app/Other.php", text: "<?php // other item merged\n", message: "other item")
        #expect(w.engine.commitsBehindMain(project: w.project, item: w.item) == 1)

        // A measurement taken before the sync is of old code: the “fresh” gate fails afterwards.
        let oldHead = GitInspector.headCommit(repoPath: w.worktree)!
        try w.db.saveMeasurement(projectId: w.project.id, itemId: w.item.id, run: RoundGateTests.run("after", "base-suite-v1", oldHead, ["A": [.pass]]))

        let newHead = try w.engine.syncWithMain(project: w.project, item: w.item)
        #expect(newHead != oldHead)
        #expect(w.engine.commitsBehindMain(project: w.project, item: w.item) == 0)
        let refreshed = try w.db.getItem(id: w.item.id)
        #expect(refreshed.baseCommit == GitInspector.refCommit(repoPath: w.repo, ref: "main"))
        #expect(FileManager.default.fileExists(atPath: w.worktree + "/app/Other.php"))
        let ctx = w.engine.gateContext(project: w.project, item: refreshed)
        #expect(GateEvaluator.freshness(ctx).status == .fail)

        // Uncommitted work in the worktree: refuse to pull main in.
        w.box.commit(w.repo, file: "app/Third.php", text: "<?php\n", message: "third")
        try "<?php // dirty\n".write(toFile: w.worktree + "/app/Fix.php", atomically: true, encoding: .utf8)
        #expect(throws: GitError.self) { try w.engine.syncWithMain(project: w.project, item: refreshed) }
    }

    @Test("Review round through the engine: reviewer must differ from the implementer (N4) and data policy is checked before anything is written")
    func reviewGuards() throws {
        let w = try Self.world(evolution: false)
        let card = try #require(try w.db.latestResultCard(itemId: w.item.id))
        try w.db.recordJob(projectId: w.project.id, itemId: w.item.id, kind: "implement", state: "succeeded", provider: "agy", model: "gemini-4-neon-medium", effort: nil, cwd: w.worktree, logPath: "/tmp/l", exitCode: 0, tokensIn: 1, tokensOut: 1, durationMs: 1)
        // The reviewer must not be the model that wrote the patch (N4).
        #expect(throws: LabDBError.self) { try w.engine.runReviewRound(project: w.project, item: w.item, plan: nil, card: card, reviewerProvider: .agy, reviewerModel: "gemini-4-neon-medium") }
        // deny_all stops a review from sending code out.
        var denied = w.project
        denied.dataPolicy = .denyAll
        try w.db.upsertProject(denied)
        #expect(throws: WorkerError.self) { try w.engine.runReviewRound(project: denied, item: w.item, plan: nil, card: card, reviewerProvider: .claude, reviewerModel: "sonnet") }
        #expect(!FileManager.default.fileExists(atPath: w.worktree + "/.soul-lab-review"), "nothing is written before the policy and the N4 checks pass")
    }

    @Test("Old measurements stay readable: a row saved before detail_json existed has no detail and still compares")
    func oldRowsStillWork() throws {
        let db = try LabDatabase(path: ":memory:")
        try db.upsertProject(Project(id: "soulcore", name: "SoulCore", repoPath: "/tmp/sc"))
        let item = try db.createItem(projectId: "soulcore", title: "x", summary: "", kind: .fix)
        let old = BaseSuiteRun(phase: "before", commit: "a", score: 1, total: 2, perCase: ["A": true, "B": false], resultPath: "/x", recordedAt: "t", suite: "base")
        try db.saveMeasurement(projectId: "soulcore", itemId: item.id, run: old)
        let back = try db.listMeasurements(itemId: item.id)
        #expect(back.count == 1 && back[0].detail == nil && back[0].perCase == old.perCase)
        let withDetail = RoundGateTests.run("after", "base", "b", ["A": [.pass], "B": [.pass]])
        try db.saveMeasurement(projectId: "soulcore", itemId: item.id, run: withDetail)
        let cmp = BaseSuiteComparator.compareBySuite(try db.listMeasurements(itemId: item.id))
        #expect(cmp.count == 1 && cmp[0].improvedCount == 1 && cmp[0].regressedCount == 0)
    }

    @Test("Waivers need a reason and are append-only; budgets and plan meta survive a reload of the database file")
    func ledgerPersistence() throws {
        let box = Sandbox()
        let file = box.root.appendingPathComponent("lab.sqlite").path
        var db = try LabDatabase(path: file)
        try db.upsertProject(Project(id: "soulcore", name: "SoulCore", repoPath: "/tmp/sc"))
        let item = try db.createItem(projectId: "soulcore", title: "x", summary: "", kind: .fix)
        var ledger = RoundLedger(db: db)
        #expect(throws: LabDBError.self) { try ledger.addWaiver(projectId: "soulcore", itemId: item.id, checkId: "regression", reason: "") }
        try ledger.addWaiver(projectId: "soulcore", itemId: item.id, checkId: "regression", reason: "ca dao động")
        try ledger.addBudget(projectId: "soulcore", itemId: item.id, suite: "base-suite-v1", phase: "before", calls: 42, source: "chunk")
        try ledger.setPlanMeta(projectId: "soulcore", itemId: item.id, PlanMeta(estimatedCalls: 100, expectedFiles: ["app/A.php"], ownSuites: ["intent-suite-v1"], approvedForMeasurement: true, order: 1, batchId: "b"))
        var cfg = RoundConfig.soulCoreDefault
        cfg.guards = [RoundConfig.guardHeldOut]
        cfg.ownerIdleMinutes = 25
        try cfg.save(db: db, projectId: "soulcore")
        db = try LabDatabase(path: file)
        ledger = RoundLedger(db: db)
        #expect(ledger.waiver(itemId: item.id, checkId: "regression") == "ca dao động")
        #expect(ledger.callsSpent(projectId: "soulcore", itemId: item.id) == 42)
        #expect(ledger.planMeta(itemId: item.id)?.ownSuites == ["intent-suite-v1"])
        let loaded = RoundConfig.load(db: db, project: Project(id: "soulcore", name: "SoulCore", repoPath: "/tmp/sc", plugins: ["evolution"]))
        #expect(loaded.guards == [RoundConfig.guardHeldOut] && loaded.ownerIdleMinutes == 25)
        #expect(loaded.regressionSuites == ["base-suite-v1", "doc-export-v1", "intent-suite-v1"])
    }
}
