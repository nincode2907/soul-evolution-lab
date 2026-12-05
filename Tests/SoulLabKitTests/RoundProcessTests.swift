import Foundation
import Testing
@testable import SoulLabKit

@Suite("Round: review adapter, planning, exports, levels, engine with real git")
struct RoundProcessTests {
    // MARK: Review

    @Test("agy is called exactly as the owner runs it, the diff goes to a file that git ignores, findings are parsed")
    func reviewAdapter() throws {
        #expect(ReviewAdapter.invocation(prompt: "BRIEF") == ["-p", "BRIEF", "--model", "gemini-4-neon-medium", "--mode", "plan", "--print-timeout", "900s"])
        #expect(ReviewAdapter.invocation(model: "m", prompt: "P", timeoutSeconds: 120).suffix(2) == ["--print-timeout", "120s"])

        let box = Sandbox()
        let repo = box.makeRepo()
        let rel = try ReviewAdapter.writeDiffFile(worktreePath: repo, patch: "diff --git a/x b/x\n+hello\n", itemId: 5, subRound: 1)
        #expect(rel == ".soul-lab-review/item-5-round-1.diff")
        #expect(FileManager.default.fileExists(atPath: repo + "/" + rel))
        #expect(box.git(repo, ["status", "--porcelain"]).isEmpty, "the diff file must not show up as a change")
        _ = try ReviewAdapter.writeDiffFile(worktreePath: repo, patch: "second", itemId: 5, subRound: 2)
        let exclude = try String(contentsOfFile: repo + "/.git/info/exclude", encoding: .utf8)
        #expect(exclude.components(separatedBy: ".soul-lab-review/").count == 2, "excluded once, not once per call")

        // The brief names the file instead of pasting the diff.
        let card = RoundGateTests.card()
        let brief = ImprovementEngine.reviewInstruction(card: card, patch: "", comparisons: [], diffFile: rel, diffBytes: 4096)
        #expect(brief.contains(".soul-lab-review/item-5-round-1.diff"))
        #expect(!brief.contains("```diff"))
        #expect(brief.contains("PHÁN QUYẾT: revise"))
    }

    @Test("Findings of a real agy review (21/11) and of the lab's own format; headings and unnamed items are not findings")
    func parseFindings() {
        let real = ReviewAdapter.parseFindings(Fx.text("agy-review-sample.txt"), reviewId: 9)
        #expect(real.count >= 2)
        #expect(real[0].severity == .major)
        #expect(real[0].location.contains("ConversationService.php"))
        #expect(real[0].text.contains("minimal"))
        #expect(real.allSatisfy { $0.reviewId == 9 })
        #expect(real.map(\.index) == Array(1...real.count))
        // “## Test coverage / 1. Whether tests exist…” names no file and no severity: not a finding.
        #expect(!real.contains { $0.text.contains("Whether tests exist") })
        #expect(ReviewAdapter.verdict(Fx.text("agy-review-sample.txt")) == "revise")

        let vi = """
        1. `app/Modules/Context/ContextEngine.php:92` — mức vừa — `digest()` được gọi cả khi cửa sổ rỗng.
        2. Thiếu test cho cửa sổ vắt qua hai tuần (mức nhẹ), xem tests/Feature/HistoryTest.php.

        Phần tôi không kiểm được: chạy test.

        PHÁN QUYẾT: accept
        """
        let f = ReviewAdapter.parseFindings(vi, reviewId: 3)
        #expect(f.count == 2)
        #expect(f[0].severity == .medium && f[0].location == "app/Modules/Context/ContextEngine.php:92")
        #expect(f[1].severity == .minor && f[1].location.hasSuffix("HistoryTest.php"))
        #expect(ReviewAdapter.parseFindings("Không có vấn đề.\n\nPHÁN QUYẾT: accept", reviewId: 1).isEmpty)
        #expect(ReviewAdapter.looksLikeReview(Fx.text("agy-review-sample.txt")))
        #expect(!ReviewAdapter.looksLikeReview("Error: -p took \"--model\" as its prompt"))
    }

    @Test("Dispositions: reject needs a reason, the latest disposition wins, second pass is tracked")
    func dispositions() throws {
        let db = try LabDatabase(path: ":memory:")
        try db.upsertProject(Project(id: "soulcore", name: "SoulCore", repoPath: "/tmp/sc"))
        let item = try db.createItem(projectId: "soulcore", title: "x", summary: "", kind: .fix)
        let ledger = RoundLedger(db: db)
        let review = try db.saveReview(projectId: "soulcore", itemId: item.id, subRound: 0, provider: "agy", model: "gemini-4-neon-medium", commit: "aaa111", verdict: "revise", text: "…")
        try ledger.saveFindings(projectId: "soulcore", itemId: item.id, [
            ReviewFinding(reviewId: review.id, index: 1, severity: .major, location: "a.php:1", text: "một"),
            ReviewFinding(reviewId: review.id, index: 2, severity: .minor, location: "b.php:2", text: "hai"),
        ])
        #expect(ledger.findings(itemId: item.id).allSatisfy { $0.disposition == .open })
        #expect(throws: LabDBError.self) { try ledger.setDisposition(projectId: "soulcore", itemId: item.id, findingId: "\(review.id)#1", .rejected, reason: "  ") }
        try ledger.setDisposition(projectId: "soulcore", itemId: item.id, findingId: "\(review.id)#1", .rejected, reason: "không áp dụng cho profile minimal")
        try ledger.setDisposition(projectId: "soulcore", itemId: item.id, findingId: "\(review.id)#2", .fixed, reason: "")
        var st = ReviewStatus.compute(reviews: try db.listReviews(itemId: item.id), findings: ledger.findings(itemId: item.id), headCommit: "aaa111")
        #expect(st.blockers.isEmpty)
        #expect(st.passes == 1)
        // The fix changed the code: the review is of old code, pass 2 is due.
        st = ReviewStatus.compute(reviews: try db.listReviews(itemId: item.id), findings: ledger.findings(itemId: item.id), headCommit: "bbb222")
        #expect(st.fixedSinceLatest)
        #expect(st.blockers.first?.contains("lượt 2") == true)
        try ledger.setDisposition(projectId: "soulcore", itemId: item.id, findingId: "\(review.id)#2", .open, reason: "")
        #expect(ledger.findings(itemId: item.id).first { $0.index == 2 }?.disposition == .open)
    }

    // MARK: Planning several items

    static let planCard = """
    ### (1) Mục tiêu
    Cửa sổ ngày cho câu hỏi lịch sử.
    ### (3) Các file dự kiến sửa
    - `app/Modules/Context/ContextEngine.php` (cửa sổ ngày)
    - config/soul.php
    - tests/Feature/HistoryWindowTest.php
    ### (4) Cách kiểm chứng
    Chạy intent-suite.
    """

    @Test("Expected files come from the plan card's section only; conflicts and merge order from hot files")
    func planner() throws {
        let files = RoundPlanner.expectedFiles(fromPlanCard: Self.planCard)
        #expect(files == ["app/Modules/Context/ContextEngine.php", "config/soul.php", "tests/Feature/HistoryWindowTest.php"])

        let cfg = RoundConfig.soulCoreDefault
        let a = BatchItemSpec(itemId: 1, title: "Cửa sổ ngày", kind: .fix, task: "t1", expectedFiles: files, ownSuites: ["intent-suite-v1"], estimatedCalls: 200)
        let b = BatchItemSpec(itemId: 2, title: "Prompt gọn", kind: .fix, task: "t2", expectedFiles: ["app/Modules/Conversation/PromptComposer.php", "config/soul.php"], estimatedCalls: 150)
        let c = BatchItemSpec(itemId: 3, title: "Sửa tài liệu", kind: .doc, task: "t3", expectedFiles: ["docs/how-it-works/steps.md"], estimatedCalls: 20)
        let d = BatchItemSpec(itemId: 4, title: "Chưa khai file", kind: .fix, task: "t4", expectedFiles: [], estimatedCalls: 100)

        #expect(RoundPlanner.conflict(a, b, hot: cfg.hotFiles).level == .high)         // both touch config/soul.php, a shared hot file
        #expect(RoundPlanner.conflict(a, c, hot: cfg.hotFiles).level == .none)
        let sameFile = BatchItemSpec(itemId: 5, title: "x", kind: .fix, task: "", expectedFiles: ["app/Modules/Curator/Grounding.php"], estimatedCalls: 1)
        let sameFile2 = BatchItemSpec(itemId: 6, title: "y", kind: .fix, task: "", expectedFiles: ["app/Modules/Curator/Grounding.php"], estimatedCalls: 1)
        #expect(RoundPlanner.conflict(sameFile, sameFile2, hot: cfg.hotFiles).level == .medium)
        let sameDir = BatchItemSpec(itemId: 7, title: "z", kind: .fix, task: "", expectedFiles: ["app/Modules/Curator/Other.php"], estimatedCalls: 1)
        #expect(RoundPlanner.conflict(sameFile, sameDir, hot: cfg.hotFiles).level == .low)
        #expect(RoundPlanner.hotFiles(in: ["PromptComposer.php", "app/X.php"], hot: cfg.hotFiles) == ["PromptComposer.php"])

        let plan = RoundPlanner.build(specs: [a, b, c, d], config: cfg)
        #expect(plan.totalCalls == 470)
        #expect(plan.warnings.contains { $0.contains("#4") && $0.contains("chưa khai file") })
        #expect(plan.warnings.contains { $0.contains("file dùng chung") })
        // Smallest blast radius first: the doc item, then the item without declared files, then the one touching fewer hot files.
        #expect(plan.mergeOrder.first == 3 || plan.mergeOrder.first == 4)
        let pos = Dictionary(uniqueKeysWithValues: plan.rows.map { ($0.spec.itemId, $0.mergeOrder) })
        #expect(pos[3]! < pos[1]! && pos[3]! < pos[2]!)
        // Items in high conflict must be re-measured after the earlier one merges.
        let later = plan.rows.first { $0.spec.itemId == ((pos[1]! > pos[2]!) ? 1 : 2) }!
        #expect(!later.remeasureAfter.isEmpty)
        #expect(plan.rows.first { $0.spec.itemId == 4 }?.worstConflict == ConflictLevel.none)
    }

    @Test("Approve all, a subset or none: only approved items may be measured")
    func approval() throws {
        let box = Sandbox()
        let repo = box.makeRepo()
        let db = try LabDatabase(path: ":memory:")
        let project = Project(id: "soulcore", name: "SoulCore", repoPath: repo, plugins: ["evolution"])
        try db.upsertProject(project)
        let i1 = try db.createItem(projectId: "soulcore", title: "một", summary: "", kind: .fix)
        let i2 = try db.createItem(projectId: "soulcore", title: "hai", summary: "", kind: .fix)
        let ledger = RoundLedger(db: db)
        let plan = RoundPlanner.build(specs: [
            BatchItemSpec(itemId: i1.id, title: "một", kind: .fix, task: "", expectedFiles: ["app/A.php"], estimatedCalls: 100),
            BatchItemSpec(itemId: i2.id, title: "hai", kind: .fix, task: "", expectedFiles: ["app/B.php"], estimatedCalls: 100),
        ], config: .soulCoreDefault)
        #expect(try RoundPlanner.recordApproval(plan: plan, approved: [], projectId: "soulcore", ledger: ledger).isEmpty)
        #expect(ledger.planMeta(itemId: i1.id)?.approvedForMeasurement == false)
        #expect(try RoundPlanner.recordApproval(plan: plan, approved: [i2.id], projectId: "soulcore", ledger: ledger) == [i2.id])
        #expect(ledger.planMeta(itemId: i1.id)?.approvedForMeasurement == false)
        #expect(ledger.planMeta(itemId: i2.id)?.approvedForMeasurement == true)
        #expect(ledger.planMeta(itemId: i2.id)?.estimatedCalls == 100)

        // The engine refuses to confirm a measurement for the item that was not approved: nothing is paid for.
        let suites = SuiteRegistry.load(repoPath: repo)
        let script = FakeEvalScript(outRoot: box.root.appendingPathComponent("out"), suites: ["default": suites.first { $0.id == "base-suite-v1" }!.taskIds])
        let engine = ImprovementEngine(paths: box.paths, db: db)
        let planned = try engine.planMeasurement(project: project, item: i1, phase: "before", requests: [SuiteRequest(suiteId: "base-suite-v1", taskIds: ["CHAT-GREETING"].filter { suites.first { $0.id == "base-suite-v1" }!.taskIds.contains($0) } + [suites.first { $0.id == "base-suite-v1" }!.taskIds[0]])])
        #expect(throws: LabDBError.self) { try engine.confirmAndRunMeasurement(project: project, item: i1, plan: planned.plan, probe: FakeOwnerProbe([.seconds(9999)]), executor: script) }
        #expect(script.calls.isEmpty)
        let ok = try engine.planMeasurement(project: project, item: i2, phase: "before", requests: [SuiteRequest(suiteId: "base-suite-v1", taskIds: [suites.first { $0.id == "base-suite-v1" }!.taskIds[0]])])
        let runs = try engine.confirmAndRunMeasurement(project: project, item: i2, plan: ok.plan, probe: FakeOwnerProbe([.seconds(9999)]), executor: script)
        #expect(runs.count == 1)
        #expect(!ok.commands.isEmpty)
    }

    // MARK: Exports and levels

    static func facts(merged: Bool = true, lead: Bool = false) -> RoundFacts {
        let own = RoundGateTests.cmp("capability-suite-v1", before: ["A": [.pass, .fail], "B": [.fail, .fail]], after: ["A": [.pass, .pass], "B": [.pass, .pass]])
        let base = RoundGateTests.cmp("base-suite-v1", before: ["X": [.pass], "NOINVENT-DURATION": [.pass]], after: ["X": [.pass], "NOINVENT-DURATION": [.fail]], flaky: FlakyRegistry(history: ["NOINVENT-DURATION"]))
        var f = RoundFacts(
            itemId: 7, title: "Khai báo năng lực trong câu trả lời", kind: .fix, branch: "lab/item-7-x", date: Date(timeIntervalSince1970: 1_790_000_000), mergeCommit: merged ? "c0ffee1" : nil,
            comparisons: [own, base], ownSuites: ["capability-suite-v1"], tests: RoundGateTests.note("tests", .ok, summary: "Tests: 1224, Failures: 3 (đã biết)"),
            ratchet: RoundGateTests.note("ratchet", .ok, summary: "211 → 177 dòng"), reviews: [RoundGateTests.review()], findings: [], callsSpent: 663
        )
        f.agentClaim = EvidenceNote(type: "agent_claim", commit: "wt222", status: .info, summary: "93%", by: "agent", isClaim: true)
        if lead {
            f.leadRuns = [RoundGateTests.run("lead", "capability-suite-v1", "c0ffee1", ["A": [.pass, .pass], "B": [.pass, .fail]])]
        }
        return f
    }

    @Test("Exports are built from recorded evidence only; missing evidence is shown as missing, never filled in")
    func exports() throws {
        let f = Self.facts(merged: true, lead: false)
        let line = RoundExports.decisionLine(f, code: "Q35")
        #expect(line.hasPrefix("| Q35 | "))
        #expect(line.contains("`capability-suite-v1` 1/4 (25,0%) → 4/4 (100,0%)"))
        #expect(line.contains("c0ffee1"))
        #expect(line.contains("tụt ở ca dao động của `base-suite-v1`: NOINVENT-DURATION"))
        #expect(RoundExports.decisionLine(Self.facts(merged: false), code: "Q35").contains("Chưa gộp"))

        let log = RoundExports.leadLogEntry(f)
        #expect(log.contains("agent nói: 93%"))
        #expect(log.contains("lead đo lại trên main: THIẾU"))      // nothing invented: the lead has not measured
        #expect(log.contains("Số lần gọi model của các lượt đo: 663"))
        #expect(log.contains("review độc lập agy/gemini-4-neon-medium 1 lượt"))
        #expect(log.contains("NOINVENT-DURATION"))
        #expect(RoundExports.missingEvidence(f).contains { $0.contains("lead chưa đo lại") })

        // Once the lead has measured, his own number is printed next to the agent's claim and the gap disappears from “missing”.
        let g = Self.facts(merged: true, lead: true)
        let log2 = RoundExports.leadLogEntry(g)
        #expect(log2.contains("agent nói: 93%"))
        #expect(log2.contains("lead đo lại trên main: `capability-suite-v1` 3/4"))
        #expect(!RoundExports.missingEvidence(g).contains { $0.contains("lead chưa đo lại") })

        // A fact-free item exports a list of what is missing and no numbers.
        let empty = RoundFacts(itemId: 1, title: "trống")
        let miss = RoundExports.missingEvidence(empty)
        #expect(miss.count >= 7)
        #expect(RoundExports.leadLogEntry(empty).contains("THIẾU: chưa có cặp số đo trước/sau"))
        #expect(RoundExports.commitMessage(empty).contains("no before/after measurement recorded"))

        let msg = RoundExports.commitMessage(f)
        #expect(msg.hasPrefix("Merge Khai báo năng lực trong câu trả lời\n\n"))
        #expect(msg.contains("capability-suite-v1 1/4 (25%) -> 4/4 (100%)"))
        #expect(msg.contains("NOINVENT-DURATION (flaky)"))
        #expect(msg.contains("Keyword-regex ratchet: 211 → 177 dòng."))

        #expect(RoundExports.nextDecisionCode(existing: [DecisionEntry(code: "Q34", dateOrSource: "", text: "", isPrinciple: false), DecisionEntry(code: "N6", dateOrSource: "", text: "", isPrinciple: true)]) == "Q35")
    }

    @Test("state.md proposal refreshes the date and adds one evidence line; levels notes keep the score; warns past 80 lines")
    func stateAndLevels() throws {
        let state = Fx.text("state-excerpt.md")
        let out = RoundExports.stateMarkdown(current: state, Self.facts())
        #expect(out.hasPrefix("Cập nhật: "))
        #expect(!out.contains("21/11/2026, sáng"))
        #expect(out.contains("Vòng «Khai báo năng lực trong câu trả lời» (#7)"))   // exported document: its own style, kept
        #expect(out.components(separatedBy: "\n").count == state.components(separatedBy: "\n").count + 1 || out.contains("## Đang ở đâu"))
        #expect(RoundExports.stateLineWarning(String(repeating: "x\n", count: 90)) != nil)
        #expect(RoundExports.stateLineWarning(out) == nil)

        let gates = SoulEvolutionParser.parseLevelsMarkdown(Fx.text("levels-excerpt.md")).level3Gates
        #expect(gates.count == 4)
        let notes = RoundExports.levelNotes(Self.facts(), gates: gates, suiteToGate: ["base-suite-v1": "Bộ 20 việc"])
        #expect(notes.contains { $0.contains("Bộ 20 việc đơn") && $0.contains("giữ nguyên, lead tự chấm") && $0.contains("24/25") })
        #expect(notes.contains { $0.contains("`capability-suite-v1` không gắn với cửa nào") })
    }

    @Test("Level view: every gate with threshold, evidence and what moves it; no invented round count")
    func levels() throws {
        let rows = LevelTracking.parseGates(levelsMarkdown: Fx.text("levels-excerpt.md"))
        let l3 = rows.filter { $0.level == 3 }
        let l4 = rows.filter { $0.level == 4 }
        #expect(l3.count == 4)
        #expect(l4.count == 5)
        let reliability = try #require(l3.first { $0.name.contains("tin cậy") })
        #expect(reliability.score == 10 && reliability.maxScore == 25)
        #expect(reliability.drivers.contains(.calendar))
        #expect(reliability.evidenceCommand?.contains("soul:reliability-report") == true)
        let tools = try #require(l3.first { $0.name.contains("Công cụ") })
        #expect(tools.drivers.contains(.ownerUse))
        let base = try #require(l3.first { $0.name.contains("Bộ 20") })
        #expect(base.drivers.contains(.round))
        let learning = try #require(l4.first { $0.name.contains("Học quy trình") })
        #expect(learning.drivers.contains(.calendar))
        #expect(l4.allSatisfy { $0.score == nil })
        let summary = LevelTracking.moverSummary(l4)
        #expect(summary.contains("không ước lượng số vòng"))

        // The reliability command's stored JSON gives the streak; a malformed paste gives nothing rather than a guess.
        let json = #"{"days":14,"from":"2026-11-08","to":"2026-11-21","longest_run":{"days":2,"active_days":2,"from":"2026-11-20","to":"2026-11-21"},"threshold":{"rate":98,"days":14,"min_active_days":14,"met":false,"aggregate_met":false}}"#
        let ev = try #require(ReliabilityEvidence.parse(json))
        #expect(ev.streakDays == 2 && ev.requiredDays == 14 && ev.met == false)
        #expect(ev.summary.contains("2/14") && ev.summary.contains("CHƯA ĐẠT"))
        #expect(ReliabilityEvidence.parse("Độ tin cậy chat: ...") == nil)

        let db = try LabDatabase(path: ":memory:")
        try db.upsertProject(Project(id: "soulcore", name: "SoulCore", repoPath: "/tmp/sc"))
        let store = LevelEvidenceStore(db: db)
        try store.save(projectId: "soulcore", command: "cmd", output: "one")
        try store.save(projectId: "soulcore", command: "cmd", output: "two")
        #expect(store.latest(projectId: "soulcore", command: "cmd")?.output == "two")
        #expect(store.latest(projectId: "soulcore", command: "other") == nil)
    }
}
