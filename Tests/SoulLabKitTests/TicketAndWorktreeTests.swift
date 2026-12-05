import Foundation
import Testing
@testable import SoulLabKit

@Suite("Tickets, measurement reports, worktrees")
struct TicketAndWorktreeTests {
    @Test("Memory gate: counts are summed over every chunk line (02/12: 1/12 on the first chunk, 3/35 for the run)")
    func chunkedVerdict() {
        var d = RunDetail()
        d.summaryLines = [
            "từ chối oan 1/12 (8,3%) · nhận nhầm 0/0 · nội dung sai 0", "trễ p50 7309 ms",
            "từ chối oan 2/12 (16,7%) · nhận nhầm 0/0 · nội dung sai 0",
            "từ chối oan 0/11 (0,0%) · nhận nhầm 0/0 · nội dung sai 1",
            "từ chối oan 0/0 · nhận nhầm 2/10 · nội dung sai 0",
        ]
        let run = BaseSuiteRun(phase: "before", commit: "a", score: 40, total: 46, perCase: [:], resultPath: "", recordedAt: "", suite: "memory-proposal-suite-v1", detail: d)
        let v = LevelTracking.verdict(gateName: "Ký ức động", run: run)
        #expect(v.met == false)
        #expect(v.line.hasPrefix("từ chối oan 3/35 (8,6%)"))
        #expect(v.line.contains("nhận nhầm 2/10") && v.line.contains("nội dung sai 1"))
    }

    @Test("Deleting a ticket removes every row that points at it, and nothing else")
    func deleteItem() throws {
        let db = try LabDatabase(path: ":memory:")
        try db.upsertProject(Project(id: "p", name: "P", repoPath: "/tmp/p"))
        let a = try db.createItem(projectId: "p", title: "a", summary: "", kind: .fix)
        let b = try db.createItem(projectId: "p", title: "b", summary: "", kind: .fix)
        try db.recordJob(projectId: "p", itemId: a.id, kind: "propose", state: "succeeded", provider: "claude", model: "m", effort: nil, cwd: "/", logPath: "/x", exitCode: 0, tokensIn: 1, tokensOut: 1, durationMs: 1, costUSD: 0.5)
        try db.recordJob(projectId: "p", itemId: b.id, kind: "propose", state: "succeeded", provider: "claude", model: "m", effort: nil, cwd: "/", logPath: "/y", exitCode: 0, tokensIn: 1, tokensOut: 1, durationMs: 1)
        _ = try db.appendRecord(projectId: "p", itemId: a.id, kind: MeasurementReport.recordKind, payloadJSON: "{}")
        try db.deleteItem(id: a.id)
        #expect(try db.listItems().map(\.id) == [b.id])
        #expect(try db.listJobs(projectId: "p").map(\.itemId) == [b.id])
        #expect(try db.records(kind: MeasurementReport.recordKind, itemId: a.id).isEmpty)
        #expect(try db.listItemEvents(itemId: a.id).isEmpty)
    }

    @Test("Report record round-trips; failing cases come with Soul's answers from result.json; the prompt names the gate verdict")
    func reportAndFailingCases() throws {
        let box = Sandbox()
        let path = box.root.appendingPathComponent("result.json")
        let json = #"{"suite":"memory-proposal-suite-v1","model":"gpt-6-luna","run_started":"2026-12-02T02:29:31+00:00","runs":[{"rows":[{"id":"OK1","input":"a","answer":"b","pass":true},{"id":"BAD1","ability":"từ chối đúng","input":"sếp muốn đạt AWS","answer":"Đã gửi đề xuất ghi nhớ","pass":false,"fail":["có đề xuất ký ức dù phải từ chối"]}]}]}"#
        try Data(json.utf8).write(to: path)
        var d = RunDetail()
        d.taskOrder = ["OK1", "BAD1"]
        d.trials = ["OK1": TaskTrials(outcomes: [.pass]), "BAD1": TaskTrials(outcomes: [.fail], failNotes: ["có đề xuất ký ức dù phải từ chối"])]
        d.resultPaths = [path.path]
        d.summaryLines = ["từ chối oan 0/1 (0,0%) · nhận nhầm 1/1 · nội dung sai 0"]
        let run = BaseSuiteRun(phase: "before", commit: "c", score: 1, total: 2, perCase: [:], resultPath: path.path, recordedAt: "2026-12-02T02:39:03Z", suite: "memory-proposal-suite-v1", detail: d)
        let cases = MeasurementReport.failingCases(run: run)
        #expect(cases.map(\.id) == ["BAD1"])
        #expect(cases.first?.turns.first?.answer == "Đã gửi đề xuất ghi nhớ")
        let gate = LevelGateRow(level: 3, name: "Ký ức động", threshold: "dưới 5%", current: "16/25 ...", score: 16, maxScore: 25, drivers: [.round], evidenceCommand: nil)
        let item = ImprovementItem(id: 3, projectId: "p", slug: "x", title: "Đo lại cửa: Ký ức động · gpt-6-luna", summary: "", kind: .eval, state: .resultReady, createdAt: "", updatedAt: "")
        let prompt = MeasurementReport.prompt(item: item, runs: [run], previous: [], suites: [], gates: [gate], level: 3)
        #expect(prompt.contains("BAD1") && prompt.contains("Đã gửi đề xuất ghi nhớ") && prompt.contains("Cửa “Ký ức động”"))
        #expect(prompt.contains("```json"))

        let db = try LabDatabase(path: ":memory:")
        try db.upsertProject(Project(id: "p", name: "P", repoPath: "/tmp/p"))
        let ticket = try db.createItem(projectId: "p", title: "t", summary: "", kind: .eval)
        let rec = MeasurementReportRecord(provider: "claude", model: "claude-sonnet-5-5", createdAt: "2026-12-02T03:00:00Z", text: "Báo cáo\n```json\n[]\n```", proposals: [], costUSD: 0.12)
        try MeasurementReport.save(db: db, projectId: "p", itemId: ticket.id, rec)
        #expect(MeasurementReport.latest(db: db, itemId: ticket.id) == rec)
        #expect(rec.commentary == "Báo cáo")
    }

    @Test("Review findings read cleanly (no list number, no “**Vừa** —” head, qualifier kept); the reviewer may read code with read-only commands")
    func findingTextAndReviewBrief() {
        let f = ReviewFinding(reviewId: 1, index: 3, severity: .medium, location: "tests/Feature/DailyAssistantTest.php:117",
                              text: "3. **Vừa, chưa xác minh** — `tests/Feature/DailyAssistantTest.php:117` theo mốc trong kế hoạch.")
        #expect(f.displayText == "_(chưa xác minh)_ `tests/Feature/DailyAssistantTest.php:117` theo mốc trong kế hoạch.")
        let g = ReviewFinding(reviewId: 1, index: 1, severity: .medium, location: "", text: "1. **Vừa** — `a.php:4` thiếu test")
        #expect(g.displayText == "`a.php:4` thiếu test")
        let card = ResultCard(id: 1, projectId: "p", itemId: 1, diffStat: "1 file", patchPath: "", verifySummary: "php-lint: ĐẠT", verdict: "offer", reasons: "", createdAt: "")
        let brief = ImprovementEngine.reviewInstruction(card: card, patch: "", comparisons: [], diffFile: ".lab-review.diff", diffBytes: 10)
        #expect(brief.contains("CHỈ ĐỌC") && brief.contains("git diff") && !brief.contains("không chạy lệnh."))
    }

    @Test("Review in the new frame: “Ý CHÍNH” is the headline, “NÊN: có thể bỏ qua” marks it skippable; an old review still gets a gist")
    func reviewGistAndAdvice() throws {
        let text = """
        1. [vừa] Ý CHÍNH: Câu xác nhận lỗi gõ dài hơn, làm hụt ngân sách prompt — rút còn nửa câu.
           NÊN: sửa
           Chi tiết: `app/Modules/Conversation/PromptComposer.php:474` thêm 2 câu.
        2. **[nhẹ]** **Ý CHÍNH:** Tên biến test chưa rõ nghĩa.
           **NÊN:** có thể bỏ qua
           Chi tiết: `tests/Feature/TypoInterpretPromptTest.php:12`
        PHÁN QUYẾT: revise
        """
        let f = ReviewAdapter.parseFindings(text, reviewId: 9)
        #expect(f.count == 2)
        #expect(f[0].headline == "Câu xác nhận lỗi gõ dài hơn, làm hụt ngân sách prompt — rút còn nửa câu." && !f[0].skippable)
        #expect(f[0].location == "app/Modules/Conversation/PromptComposer.php:474" && f[0].severity == .medium)
        #expect(f[1].skippable && f[1].severity == .minor && f[1].headline == "Tên biến test chưa rõ nghĩa.")
        // Stored before the fields existed: decodes, and the headline comes from the text without file names.
        let old = try JSONDecoder().decode(ReviewFinding.self, from: Data(#"{"reviewId":1,"index":2,"severity":"vừa","location":"x.php:476","text":"2. **Vừa** — `app/Modules/Conversation/ConversationService.php:476` theo mốc trong kế hoạch. Prompt dài hơn làm giảm ngân sách ngữ cảnh. Cần đo lại.","disposition":"open","reason":""}"#.utf8))
        #expect(old.gist.isEmpty && !old.skippable)
        #expect(old.headline == "Prompt dài hơn làm giảm ngân sách ngữ cảnh.")
        let card = ResultCard(id: 1, projectId: "p", itemId: 1, diffStat: "1 file", patchPath: "", verifySummary: "php-lint: ĐẠT", verdict: "offer", reasons: "", createdAt: "")
        let brief = ImprovementEngine.reviewInstruction(card: card, patch: "", comparisons: [], testEvidence: "- PHPUnit ở abc: Tests: 472, OK")
        #expect(brief.contains("Ý CHÍNH:") && brief.contains("NÊN: sửa | có thể bỏ qua") && brief.contains("PHPUnit ở abc"))
    }

    @Test("A ticket's test plan: approved once, read back, withdrawn by a newer empty record")
    func ticketTestPlan() throws {
        let db = try LabDatabase(path: ":memory:")
        try db.upsertProject(Project(id: "p", name: "P", repoPath: "/tmp/p"))
        let t = try db.createItem(projectId: "p", title: "t", summary: "", kind: .fix)
        #expect(TicketTestPlans.current(db: db, itemId: t.id) == nil)
        let plan = TicketTestPlan(suites: ["base-suite-v1"], expectations: true, soulModel: "gpt-6-luna", judgeModel: "claude-sonnet-5-5")
        try TicketTestPlans.save(db: db, projectId: "p", itemId: t.id, plan)
        #expect(TicketTestPlans.current(db: db, itemId: t.id) == plan)
        #expect(plan.line == "base-suite-v1 · kỳ vọng trên tin nhắn thật · Soul gpt-6-luna · chấm claude-sonnet-5-5")
        try TicketTestPlans.save(db: db, projectId: "p", itemId: t.id, nil)
        #expect(TicketTestPlans.current(db: db, itemId: t.id) == nil)
        #expect(RoundConfig.soulCoreTestCommand.contains("--network none") && RoundConfig.soulCoreTestCommand.contains("APP_KEY"))
    }

    @Test("A worker that could not run git: the lab commits what it left (ignored files stay out); nothing left → nil")
    func labCommitsForWorker() throws {
        let box = Sandbox()
        let repo = box.makeRepo()
        box.git(repo, ["config", "user.name", "t"])
        box.git(repo, ["config", "user.email", "t@t"])
        try FileManager.default.createDirectory(atPath: repo + "/eval", withIntermediateDirectories: true)
        try "eval/lab-expect-*.json\n".write(toFile: repo + "/.git/info/exclude", atomically: true, encoding: .utf8)
        try "changed".write(toFile: repo + "/worker.txt", atomically: true, encoding: .utf8)
        try "{}".write(toFile: repo + "/eval/lab-expect-item6.json", atomically: true, encoding: .utf8)
        let before = GitInspector.refCommit(repoPath: repo, ref: "HEAD")
        let c = try #require(try GitInspector.commitPending(worktreePath: repo, message: "Vòng 1.0: t\n\nMy Lab commit thay worker."))
        #expect(c.files == 1 && GitInspector.refCommit(repoPath: repo, ref: "HEAD") != before)
        let diff = try GitInspector.diffSummary(worktreePath: repo, baseRef: before ?? "HEAD~1")
        #expect(diff.changedFiles == ["worker.txt"])
        #expect(try GitInspector.commitPending(worktreePath: repo, message: "x") == nil)
        #expect((WorktreeOps.diskBytes(path: repo) ?? 0) > 0)
        #expect(WorktreeOps.sizeText(1_610_612_736) == "1.5 GB" && WorktreeOps.sizeText(52_428_800) == "50 MB")

        let db = try LabDatabase(path: ":memory:")
        try db.upsertProject(Project(id: "p", name: "P", repoPath: repo))
        let ticket = try db.createItem(projectId: "p", title: "t", summary: "", kind: .fix)
        WorkerReports.save(db: db, projectId: "p", itemId: ticket.id, WorkerReport(subRound: 0, by: "Claude · claude-sonnet-5-5", text: "Đã sửa 2 file"))
        WorkerReports.save(db: db, projectId: "p", itemId: ticket.id, WorkerReport(subRound: 1, by: "Codex · gpt-6.1-terra", text: "Sửa theo review"))
        #expect(WorkerReports.all(db: db, itemId: ticket.id).map(\.subRound) == [0, 1])
    }

    @Test("Worktrees: merged and clean / merged with leftovers / open, read from a real git repo; removal rules")
    func worktreeStates() throws {
        let box = Sandbox()
        let repo = box.makeRepo()
        let done = box.root.appendingPathComponent("wt-done").path, open = box.root.appendingPathComponent("wt-open").path
        box.git(repo, ["worktree", "add", "-b", "feat/done", done, "main"])
        box.git(repo, ["worktree", "add", "-b", "feat/open", open, "main"])
        try "x".write(toFile: open + "/new.txt", atomically: true, encoding: .utf8)
        box.git(open, ["add", "new.txt"])
        box.git(open, ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-m", "open work"])
        try "dirty".write(toFile: open + "/scratch.txt", atomically: true, encoding: .utf8)

        let states = WorktreeOps.states(repoPath: repo, defaultBranch: "main")
        let d = try #require(states.first { $0.branch == "feat/done" })
        let o = try #require(states.first { $0.branch == "feat/open" })
        #expect(states.first { $0.isMain }?.verdict == .main)
        #expect(d.verdict == .doneClean && d.advice.contains("Xoá được"))
        #expect(o.verdict == .open && o.ahead == 1 && o.dirtyFiles == ["scratch.txt"])
        #expect(o.advice.contains("1 commit chưa vào main") && o.advice.contains("1 file chưa commit"))
        #expect(WorktreeOps.facts(repoPath: repo, defaultBranch: "main", state: o).contains("open work"))
        #expect(WorktreeOps.advice(from: "…\nKHUYÊN: xoá worktree, giữ nhánh") == "KHUYÊN: xoá worktree, giữ nhánh")
        // “Xem tình trạng” advises what to do next; its “LỆNH LÀM TIẾP” prefills “Làm tiếp” (empty or placeholder → nothing).
        let prompt = WorktreeOps.reviewPrompt(facts: "FACTS")
        #expect(prompt.contains("FACTS") && prompt.contains("KHUYÊN: làm tiếp") && prompt.contains("LỆNH LÀM TIẾP"))
        #expect(WorktreeOps.nextInstruction(from: "…\nKHUYÊN: làm tiếp\nLỆNH LÀM TIẾP: viết test cho parser rồi sửa lỗi ngày") == "viết test cho parser rồi sửa lỗi ngày")
        #expect(WorktreeOps.nextInstruction(from: "KHUYÊN: xoá\nLỆNH LÀM TIẾP:") == nil)
        #expect(WorktreeOps.nextInstruction(from: "LỆNH LÀM TIẾP: <một câu lệnh>") == nil)

        // Uncommitted files need the owner's explicit “bỏ”; the main worktree is never removed.
        #expect(throws: LabDBError.self) { try WorktreeOps.remove(repoPath: repo, state: o, discardChanges: false, deleteBranch: false, forceBranch: false) }
        #expect(throws: LabDBError.self) { try WorktreeOps.remove(repoPath: repo, state: states.first { $0.isMain }!, discardChanges: true, deleteBranch: true, forceBranch: true) }
        try WorktreeOps.remove(repoPath: repo, state: d, discardChanges: false, deleteBranch: true, forceBranch: false)
        #expect(!FileManager.default.fileExists(atPath: done))
        #expect(!box.git(repo, ["branch", "--list", "feat/done"]).contains("feat/done"))
        // An unmerged branch is kept unless forced.
        #expect(throws: LabDBError.self) { try WorktreeOps.remove(repoPath: repo, state: o, discardChanges: true, deleteBranch: true, forceBranch: false) }
        #expect(!FileManager.default.fileExists(atPath: open))
        #expect(box.git(repo, ["branch", "--list", "feat/open"]).contains("feat/open"))
    }
}
