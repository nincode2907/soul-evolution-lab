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
        #expect(prompt.contains("BAD1") && prompt.contains("Đã gửi đề xuất ghi nhớ") && prompt.contains("Cửa «Ký ức động»"))
        #expect(prompt.contains("```json"))

        let db = try LabDatabase(path: ":memory:")
        try db.upsertProject(Project(id: "p", name: "P", repoPath: "/tmp/p"))
        let ticket = try db.createItem(projectId: "p", title: "t", summary: "", kind: .eval)
        let rec = MeasurementReportRecord(provider: "claude", model: "claude-sonnet-5-5", createdAt: "2026-12-02T03:00:00Z", text: "Báo cáo\n```json\n[]\n```", proposals: [], costUSD: 0.12)
        try MeasurementReport.save(db: db, projectId: "p", itemId: ticket.id, rec)
        #expect(MeasurementReport.latest(db: db, itemId: ticket.id) == rec)
        #expect(rec.commentary == "Báo cáo")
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

        // Uncommitted files need the owner's explicit «bỏ»; the main worktree is never removed.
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
