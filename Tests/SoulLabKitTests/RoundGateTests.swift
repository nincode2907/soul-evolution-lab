import Foundation
import Testing
@testable import SoulLabKit

@Suite("Round: gates, test evidence, ratchet, known failures")
struct RoundGateTests {
    static func item(base: String? = "main111") -> ImprovementItem {
        ImprovementItem(id: 7, projectId: "soulcore", slug: "x", title: "Sửa X", summary: "", kind: .fix, state: .resultReady, baseCommit: base, branch: "lab/item-7-x", worktreePath: "/tmp/wt", createdAt: "t", updatedAt: "t")
    }

    static func run(_ phase: String, _ suite: String, _ commit: String, _ trials: [String: [TaskOutcome]]) -> BaseSuiteRun {
        let d = RunDetail(trials: trials.mapValues { TaskTrials(outcomes: $0) }, taskOrder: trials.keys.sorted(), suiteName: suite)
        return BaseSuiteComparator.run(from: d, phase: phase, commit: commit, resultPath: "/x", suite: suite)
    }

    static func cmp(_ suite: String, before: [String: [TaskOutcome]], after: [String: [TaskOutcome]], head: String = "wt222", base: String = "main111", flaky: FlakyRegistry = FlakyRegistry()) -> SuiteComparison {
        BaseSuiteComparator.compareBySuite([run("before", suite, base, before), run("after", suite, head, after)], flaky: flaky)[0]
    }

    static func card(_ verdict: String = "offer") -> ResultCard {
        ResultCard(id: 1, projectId: "soulcore", itemId: 7, diffStat: "1 file", patchPath: "/tmp/p", verifySummary: "php-lint: ĐẠT", verdict: verdict, reasons: verdict == "offer" ? "" : "Có lệnh kiểm trượt.", decision: nil, decidedAt: nil, mergeCommit: nil, createdAt: "t")
    }

    static func review(commit: String = "wt222", verdict: String = "accept", id: Int64 = 1) -> ReviewRecord {
        ReviewRecord(id: id, projectId: "soulcore", itemId: 7, subRound: 0, provider: "agy", model: "gemini-4-neon-medium", commit: commit, verdict: verdict, text: "…", createdAt: "t")
    }

    static func note(_ type: String, _ status: EvidenceNote.Status, commit: String = "wt222", summary: String = "ok", details: [String] = []) -> EvidenceNote {
        EvidenceNote(type: type, commit: commit, status: status, summary: summary, details: details, by: "lab")
    }

    /// A context where every gate is green; each test breaks one thing.
    static func green() -> GateContext {
        let own = cmp("capability-suite-v1", before: ["A": [.fail], "B": [.fail], "C": [.pass]], after: ["A": [.pass], "B": [.pass], "C": [.pass]])
        let base = cmp("base-suite-v1", before: ["X": [.pass], "Y": [.pass]], after: ["X": [.pass], "Y": [.pass]])
        let doc = cmp("doc-export-v1", before: ["D": [.pass]], after: ["D": [.pass]])
        let intent = cmp("intent-suite-v1", before: ["I": [.pass]], after: ["I": [.pass]])
        var c = GateContext(
            item: item(), config: .soulCoreDefault, card: card(), comparisons: [own, base, doc, intent], ownSuites: ["capability-suite-v1"], worktreeHead: "wt222",
            tests: note("tests", .ok, summary: "Tests: 1224, Failures: 3"), knownFailures: KnownFailureList(known: ["SkillRegistryTest"]), ratchet: note("ratchet", .ok, summary: "211 → 177"),
            reviews: [review()], findings: []
        )
        c.leadRemeasure = nil
        return c
    }

    @Test("All gates green: Merge opens; the lead's re-measurement on main is post-merge and does not block")
    func allGreen() {
        let report = GateEvaluator.evaluate(Self.green())
        #expect(report.canMerge, "\(report.blockers)")
        let lead = report.checks.first { $0.id == "lead_remeasure" }
        #expect(lead?.status == .pending)
        #expect(lead?.blocksMerge == false)
        #expect(report.postMerge.count == 1)
        // The three optional guards are off until the owner decides, and they never block while off.
        #expect(report.checks.filter(\.isGuard).allSatisfy { $0.status == .off })
    }

    @Test("Each gate blocks on its own: own suite not better, regression, pending measurement, tests, ratchet, review")
    func eachGateBlocks() {
        // Own suite not better (N6): equal numbers are not «better».
        var c = Self.green()
        c.comparisons[0] = Self.cmp("capability-suite-v1", before: ["A": [.pass]], after: ["A": [.pass]])
        var r = GateEvaluator.evaluate(c)
        #expect(!r.canMerge)
        #expect(r.checks.first { $0.id == "own_suite" }?.status == .fail)

        // A hard regression on a regression suite fails and cannot be waived.
        c = Self.green()
        c.comparisons[1] = Self.cmp("base-suite-v1", before: ["X": [.pass], "Y": [.pass]], after: ["X": [.fail], "Y": [.pass]])
        c.waivers["regression"] = "tôi chấp nhận"
        r = GateEvaluator.evaluate(c)
        #expect(r.checks.first { $0.id == "regression" }?.status == .fail)
        #expect(!r.canMerge)

        // A regression suite not measured at all is pending, not green.
        c = Self.green()
        c.comparisons.removeAll { $0.suite == "intent-suite-v1" }
        r = GateEvaluator.evaluate(c)
        #expect(r.checks.first { $0.id == "regression" }?.status == .pending)
        #expect(r.checks.first { $0.id == "regression" }?.detail.contains("intent-suite-v1") == true)

        // «After» measured on an older commit than the worktree's: stale.
        c = Self.green()
        c.worktreeHead = "wt999"
        r = GateEvaluator.evaluate(c)
        #expect(r.checks.first { $0.id == "fresh" }?.status == .fail)
        #expect(r.checks.first { $0.id == "tests" }?.status == .pending)   // the test run is of wt222 too
        #expect(r.checks.first { $0.id == "review" }?.status == .pending)

        // A «before» run of another commit than the item's base: stale too.
        c = Self.green()
        c.item.baseCommit = "main999"
        #expect(GateEvaluator.evaluate(c).checks.first { $0.id == "fresh" }?.status == .fail)

        // Tests: a failure outside the known list fails, a known one passes (evidence status is decided by the engine).
        c = Self.green()
        c.tests = Self.note("tests", .fail, summary: "Tests: 1224, Failures: 4 — 1 lỗi MỚI", details: ["Tests\\Feature\\NewTest::test_x"])
        r = GateEvaluator.evaluate(c)
        #expect(r.checks.first { $0.id == "tests" }?.status == .fail)
        #expect(r.checks.first { $0.id == "tests" }?.detail.contains("NewTest") == true)

        // Ratchet up.
        c = Self.green()
        c.ratchet = Self.note("ratchet", .fail, summary: "177 → 178 dòng, TĂNG", details: ["Modules/Curator/MemoryIntent.php: 23 → 24"])
        #expect(GateEvaluator.evaluate(c).checks.first { $0.id == "ratchet" }?.status == .fail)

        // verify (php-lint, forbidden paths)
        c = Self.green()
        c.card = Self.card("not_offered")
        #expect(GateEvaluator.evaluate(c).checks.first { $0.id == "verify" }?.status == .fail)
    }

    @Test("Flaky tasks are explicit: a drop on a flaky task needs a decision; a written waiver unlocks it, a hard fail never")
    func flakyDecision() {
        var c = Self.green()
        let flaky = FlakyRegistry(history: ["NOINVENT-DURATION"])
        c.comparisons[1] = Self.cmp("base-suite-v1", before: ["X": [.pass], "NOINVENT-DURATION": [.pass]], after: ["X": [.pass], "NOINVENT-DURATION": [.fail]], flaky: flaky)
        var r = GateEvaluator.evaluate(c)
        let reg = r.checks.first { $0.id == "regression" }
        #expect(reg?.status == .needsDecision)
        #expect(reg?.detail.contains("NOINVENT-DURATION") == true)
        #expect(reg?.isWaivable == true)
        #expect(!r.canMerge)
        c.waivers["regression"] = "Ca dao động từ trước (lượt lặp 1/2 trên main), đo lại ba lần cho 2/3."
        r = GateEvaluator.evaluate(c)
        #expect(r.checks.first { $0.id == "regression" }?.status == .waived)
        #expect(r.checks.first { $0.id == "regression" }?.waiverReason?.contains("dao động") == true)
        #expect(r.canMerge)
    }

    @Test("Review gate: needs a review of the current code, every finding dispositioned; a fix means a second pass")
    func reviewGate() {
        var c = Self.green()
        c.reviews = []
        #expect(GateEvaluator.evaluate(c).checks.first { $0.id == "review" }?.status == .pending)

        let f1 = ReviewFinding(reviewId: 1, index: 1, severity: .major, location: "app/X.php:10", text: "lỗi")
        var open = f1
        open.disposition = .open
        c = Self.green()
        c.findings = [open]
        var r = GateEvaluator.evaluate(c)
        #expect(r.checks.first { $0.id == "review" }?.status == .pending)
        #expect(r.checks.first { $0.id == "review" }?.detail.contains("chưa xử lý") == true)

        var fixed = f1
        fixed.disposition = .fixed
        c.findings = [fixed]
        #expect(GateEvaluator.evaluate(c).checks.first { $0.id == "review" }?.status == .pass)
        // After the fix the worktree moved: the review is of old code, a second pass is needed.
        c.worktreeHead = "wt333"
        c.comparisons = []
        r = GateEvaluator.evaluate(c)
        let review = r.checks.first { $0.id == "review" }
        #expect(review?.status == .pending)
        #expect(review?.detail.contains("lượt 2") == true)

        var rejected = f1
        rejected.disposition = .rejected
        rejected.reason = "không áp dụng"
        c = Self.green()
        c.findings = [rejected]
        #expect(GateEvaluator.evaluate(c).checks.first { $0.id == "review" }?.status == .pass)
        c.reviews = [Self.review(verdict: "reject")]
        #expect(GateEvaluator.evaluate(c).checks.first { $0.id == "review" }?.status == .fail)
        c.reviews = [Self.review(verdict: "unknown")]
        #expect(GateEvaluator.evaluate(c).checks.first { $0.id == "review" }?.status == .pending)
    }

    @Test("Lead's own re-measurement on main is recorded apart from the agent's claim; a lower number is not «ok»")
    func leadVersusAgent() {
        var c = Self.green()
        c.agentClaim = EvidenceNote(type: "agent_claim", commit: "wt222", status: .info, summary: "93%", by: "agent", isClaim: true)
        var lead = GateEvaluator.evaluate(c).checks.first { $0.id == "lead_remeasure" }
        #expect(lead?.detail.contains("lời agent: 93%") == true)
        #expect(lead?.detail.contains("chưa có số đo của lead") == true)
        c.leadRemeasure = Self.note("lead_remeasure", .fail, commit: "main555", summary: "`capability-suite-v1` 6/9 (66,7%)", details: ["thấp hơn số đo «sau» của agent"])
        lead = GateEvaluator.evaluate(c).checks.first { $0.id == "lead_remeasure" }
        #expect(lead?.status == .fail)
        #expect(lead?.detail.contains("lead đo: `capability-suite-v1` 6/9") == true)
    }

    @Test("Optional guards: off by default, pending without evidence when on, never silent")
    func guards() {
        var c = Self.green()
        c.config.guards = [RoundConfig.guardPromptSize, RoundConfig.guardHeldOut, RoundConfig.guardCriteriaParty]
        c.config.heldOutSuites = ["held-out-v1"]
        var r = GateEvaluator.evaluate(c)
        #expect(r.checks.first { $0.id == "guard_prompt_size" }?.status == .pending)
        #expect(r.checks.first { $0.id == "guard_held_out" }?.status == .pending)
        #expect(r.checks.first { $0.id == "guard_criteria_party" }?.status == .pass)   // the patch does not touch eval/
        #expect(!r.canMerge)

        c.promptSize = Self.note("prompt_size", .ok, summary: "mọi phần không tăng")
        c.heldOutMeasured = ["held-out-v1"]
        c.diffTouchesEval = true
        r = GateEvaluator.evaluate(c)
        #expect(r.checks.first { $0.id == "guard_prompt_size" }?.status == .pass)
        #expect(r.checks.first { $0.id == "guard_held_out" }?.status == .pass)
        #expect(r.checks.first { $0.id == "guard_criteria_party" }?.status == .pending)   // eval/ changed: someone else must confirm
        c.criteriaAck = EvidenceNote(type: "criteria_ack", commit: "wt222", status: .ok, summary: "đã đọc từng ca đổi", by: "owner")
        r = GateEvaluator.evaluate(c)
        #expect(r.checks.first { $0.id == "guard_criteria_party" }?.status == .pass)
        #expect(r.canMerge, "\(r.blockers)")

        let cmp = PromptSizeRatchet.compare(base: ["identity": 900, "rules": 1200], now: ["identity": 900, "rules": 1300, "new": 5])
        #expect(!cmp.passed)
        #expect(cmp.grew == ["new: 0 → 5", "rules: 1200 → 1300"])
    }

    @Test("A project without suites (generic) only needs the verify gate; unrequired gates say «không áp dụng»")
    func genericProject() {
        var c = GateContext(item: Self.item(), config: .generic, card: Self.card(), comparisons: [], worktreeHead: "wt222")
        var r = GateEvaluator.evaluate(c)
        #expect(r.canMerge)
        #expect(r.checks.first { $0.id == "own_suite" }?.status == .off)
        c.card = Self.card("not_offered")
        r = GateEvaluator.evaluate(c)
        #expect(!r.canMerge)
    }

    // MARK: Test output, known failures, ratchet

    static let phpunitFailed = """
    PHPUnit 12.5.40 by Sebastian Bergmann and contributors.

    Runtime:       PHP 8.5.12
    Configuration: /app/phpunit.xml

    \u{1B}[31;1mF\u{1B}[0m...\u{1B}[41;37mF\u{1B}[0m.....

    Time: 01:02.845, Memory: 62.50 MB

    There were 3 failures:

    1) Tests\\Feature\\PromptComposerTest::test_custom_persona_is_rendered_and_budget_holds
    Failed asserting that 6295 is less than or equal to 4560.

    /app/tests/Feature/PromptComposerTest.php:88

    2) Tests\\Feature\\SkillRegistryTest::test_form_inline_script
    Failed asserting that false is true.

    3) Tests\\Feature\\MemoryNewTest::test_something with data set "#0"
    Failed asserting that two arrays are identical.

    There was 1 risky test:

    1) Tests\\Feature\\RiskyTest::test_risky

    \u{1B}[37;41mFAILURES!\u{1B}[0m
    \u{1B}[37;41mTests: 1224\u{1B}[0m\u{1B}[37;41m, Assertions: 4431\u{1B}[0m\u{1B}[37;41m, Failures: 3\u{1B}[0m\u{1B}[37;41m.\u{1B}[0m
    """

    @Test("PHPUnit 12 output: failed tests listed, ANSI stripped, risky tests not counted, a crash is not green")
    func phpunitParsing() {
        let rep = PhpUnitOutputParser.parse(Self.phpunitFailed)
        #expect(rep.tests == 1224)
        #expect(rep.finished)
        #expect(rep.failed == [
            "Tests\\Feature\\PromptComposerTest::test_custom_persona_is_rendered_and_budget_holds",
            "Tests\\Feature\\SkillRegistryTest::test_form_inline_script",
            "Tests\\Feature\\MemoryNewTest::test_something",
        ])
        #expect(rep.summary.hasPrefix("Tests: 1224"))
        let ok = PhpUnitOutputParser.parse("PHPUnit 12.5.40\n\nOK (1224 tests, 4431 assertions)\n")
        #expect(ok.finished && ok.failed.isEmpty && ok.tests == 1224)
        // Real output of one test run through the lab's test command (21/11/2026, `--filter KeywordRegexRatchetTest`), with its ANSI colours.
        let real = PhpUnitOutputParser.parse("PHPUnit 12.5.40 by Sebastian Bergmann and contributors.\n\nRuntime:       PHP 8.4.27\nConfiguration: /app/phpunit.xml\n\n.        1 / 1 (100%)\n\nTime: 00:00.194, Memory: 42.50 MB\n\n\u{1B}[30;42mOK (1 test, 2 assertions)\u{1B}[0m\n")
        #expect(real.finished && real.tests == 1 && real.failed.isEmpty)
        let crash = PhpUnitOutputParser.parse("PHPUnit 12.5.40\n\nFatal error: Allowed memory size of 268435456 bytes exhausted\n")
        #expect(!crash.finished)
    }

    @Test("Known failures are read from the project's state.md; the excluded test is not a known failure")
    func knownFailures() {
        let known = KnownFailureList.parse(stateMarkdown: Fx.text("state-excerpt.md"))
        #expect(known.known == ["PromptComposerTest::test_custom_persona_is_rendered_and_budget_holds", "SkillRegistryTest", "GeneratedToolsExportTest::test_nothing_is_on_by_default"])
        #expect(known.excluded == ["test_a_decompression_bomb_is_refused"])
        let rep = PhpUnitOutputParser.parse(Self.phpunitFailed)
        #expect(known.unexpected(in: rep) == ["Tests\\Feature\\MemoryNewTest::test_something"])   // the other two are known (a whole class matches any of its tests)
        #expect(known.covers("Tests\\Feature\\SkillRegistryTest::test_anything"))
        #expect(!known.covers("Tests\\Feature\\PromptComposerTest::test_other_method"))
    }

    @Test("Engine records tests: only known failures = ok; a new failure or no summary line = fail; not green by default")
    func engineRecordsTests() throws {
        let box = Sandbox()
        let repo = box.makeRepo(files: ["docs/evolution/state.md": Fx.text("state-excerpt.md")])
        let db = try LabDatabase(path: ":memory:")
        let project = Project(id: "soulcore", name: "SoulCore", repoPath: repo, plugins: ["evolution"])
        try db.upsertProject(project)
        var item = try db.createItem(projectId: "soulcore", title: "x", summary: "", kind: .fix)
        item.worktreePath = repo
        let engine = ImprovementEngine(paths: box.paths, db: db)
        // Today's three known failures only (the fixture output has one more): fail.
        let bad = try engine.recordTestOutput(project: project, item: item, output: Self.phpunitFailed, commit: "abc")
        #expect(bad.status == .fail)
        #expect(bad.details == ["Tests\\Feature\\MemoryNewTest::test_something"])
        let onlyKnown = Self.phpunitFailed.replacingOccurrences(of: "3) Tests\\Feature\\MemoryNewTest::test_something with data set \"#0\"", with: "3) Tests\\Feature\\GeneratedToolsExportTest::test_nothing_is_on_by_default")
        let good = try engine.recordTestOutput(project: project, item: item, output: onlyKnown, commit: "abc")
        #expect(good.status == .ok)
        #expect(good.summary.contains("đã biết"))
        let none = try engine.recordTestOutput(project: project, item: item, output: "Fatal error: memory", exitCode: 255, commit: "abc")
        #expect(none.status == .fail)
        #expect(RoundLedger(db: db).latestEvidence(itemId: item.id, type: "tests")?.status == .fail)
    }

    @Test("Ratchet port matches the PHP test: real baseline file total and per-file counts; it only may go down")
    func ratchet() throws {
        let baseline = try #require(KeywordRatchet.baseline(json: Fx.data("keyword-regex-baseline.json")))
        #expect(baseline.values.reduce(0, +) == 177)
        #expect(baseline.count > 30)

        // Same count: pass. One more regex-list line in a file: grew. Fewer: shrank (lower the baseline).
        var now = baseline
        #expect(KeywordRatchet.compare(baseline: baseline, now: now).passed)
        now["Modules/Curator/MemoryIntent.php"] = (now["Modules/Curator/MemoryIntent.php"] ?? 0) + 1
        now["Modules/NewFile.php"] = 1
        let up = KeywordRatchet.compare(baseline: baseline, now: now)
        #expect(!up.passed)
        #expect(up.grew.count == 2)
        var down = baseline
        down["Modules/Curator/MemoryIntent.php"] = 20
        let lower = KeywordRatchet.compare(baseline: baseline, now: down)
        #expect(lower.passed && lower.shrank.count == 1)

        // The counting itself: the same pattern as KeywordRegexRatchetTest.
        let box = Sandbox()
        let app = box.root.appendingPathComponent("app", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try "<?php\n$a = '/(foo|bar|baz|qux)/';\n$b = '/(one|two)/';\n// (alpha|beta|gamma|delta) no quote\n$c = \"(?:red|green|blue|pink)\";\n".write(to: app.appendingPathComponent("R.php"), atomically: true, encoding: .utf8)
        #expect(KeywordRatchet.counts(appDir: app.path) == ["R.php": 2])

        // On the real soul-core checkout the port gives exactly the committed baseline.
        if let core = Fx.soulCore {
            let real = KeywordRatchet.counts(appDir: core + "/app")
            let committed = try #require(KeywordRatchet.baseline(json: Data(contentsOf: URL(fileURLWithPath: core + "/tests/Fixtures/keyword-regex-baseline.json"))))
            #expect(KeywordRatchet.compare(baseline: committed, now: real).grew.isEmpty, "port counts more than the PHP test: \(KeywordRatchet.compare(baseline: committed, now: real).grew)")
            #expect(real.values.reduce(0, +) == committed.values.reduce(0, +), "counts differ from the committed baseline")
        }
    }

    @Test("Brief rules of a round: Q29, no generated docs HTML, shared hot files reported; generated HTML in a diff is a violation")
    func briefRules() {
        let b = BriefBuilder.fixedInvariantBlocks
        #expect(b.contains("Q29"))
        #expect(b.contains("không viết câu trong prompt nhắm vào một ca"))
        #expect(b.contains("docs/**/*.html"))
        #expect(b.contains("PromptComposer.php") && b.contains("config/soul.php"))
        #expect(b.contains("không khởi động lại container"))
        #expect(b.contains("Không ghi vào DB thật"))
        #expect(BriefBuilder.violatesForbiddenPaths(["app/X.php", "docs/evolution/state.html", "docs/how-it-works/steps.md"]) == ["docs/evolution/state.html"])
        // Even an «Đánh giá» item may not commit generated HTML.
        #expect(BriefBuilder.violatesForbiddenPaths(["docs/baselines/x.html"], kind: .eval) == ["docs/baselines/x.html"])
        #expect(RoundPlanner.hotFiles(in: ["app/Modules/Context/ContextEngine.php", "app/Other.php"], hot: RoundConfig.soulCoreDefault.hotFiles) == ["app/Modules/Context/ContextEngine.php"])
    }
}
