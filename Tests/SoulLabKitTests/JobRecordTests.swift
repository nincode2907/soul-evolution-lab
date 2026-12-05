import Foundation
import SQLite3
import Testing
@testable import SoulLabKit

@Suite("Chi phí: lượt AI không thuộc ticket nào")
struct JobRecordTests {
    static func tempDir() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("jobs-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func project(_ id: String) -> Project {
        Project(id: id, name: id, repoPath: "/tmp/\(id)", rulesFiles: [], verifyCommands: [:], priority: 1, plugins: [], dataPolicy: .allowAll)
    }

    @Test func aCallWithoutATicketIsRecordedAndCounted() throws {
        let db = try LabDatabase(path: ":memory:")
        try db.upsertProject(Self.project("my-lab"))
        try db.recordJob(projectId: "my-lab", itemId: 0, kind: "implement", state: "succeeded", provider: "claude", model: "claude-sonnet-5-5",
                         effort: "high", cwd: "/tmp", logPath: "/tmp/a.log", exitCode: 0, tokensIn: 100, tokensOut: 50, durationMs: 1200, costUSD: 0.31)
        let jobs = try db.listJobs(projectId: "my-lab", limit: 10)
        #expect(jobs.count == 1)
        #expect(jobs[0].itemId == 0)
        #expect(abs(jobs[0].costUSD - 0.31) < 0.0001)
    }

    @Test func anOldTableThatRefusedThemIsRebuiltWithItsRows() throws {
        let dir = Self.tempDir()
        let path = dir.appendingPathComponent("lab.sqlite").path
        do {
            let db = try LabDatabase(path: path)
            try db.upsertProject(Self.project("p"))
            _ = db
        }
        // Back to the first version of the table: item_id demanded, one old row in it.
        var raw: OpaquePointer?
        #expect(sqlite3_open(path, &raw) == SQLITE_OK)
        let legacy = """
        PRAGMA foreign_keys = OFF;
        DROP TABLE job;
        CREATE TABLE job (id INTEGER PRIMARY KEY AUTOINCREMENT, project_id TEXT NOT NULL REFERENCES project(id), item_id INTEGER NOT NULL REFERENCES item(id),
            kind TEXT NOT NULL, state TEXT NOT NULL, provider TEXT NOT NULL, model TEXT NOT NULL, effort TEXT, cwd TEXT NOT NULL, log_path TEXT NOT NULL,
            started_at TEXT NOT NULL, ended_at TEXT, exit_code INTEGER, tokens_in INTEGER NOT NULL DEFAULT 0, tokens_out INTEGER NOT NULL DEFAULT 0,
            duration_ms INTEGER NOT NULL DEFAULT 0, tokens_cached INTEGER NOT NULL DEFAULT 0, cost_usd REAL NOT NULL DEFAULT 0);
        INSERT INTO item (id, project_id, slug, title, summary, kind, state, created_at, updated_at) VALUES (7, 'p', 's', 't', '', 'fix', 'draft', 'x', 'x');
        INSERT INTO job (project_id, item_id, kind, state, provider, model, cwd, log_path, started_at, cost_usd) VALUES ('p', 7, 'implement', 'succeeded', 'claude', 'm', '/', '/old.log', '2026-12-01T00:00:00Z', 2.5);
        """
        #expect(sqlite3_exec(raw, legacy, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(raw)

        let db = try LabDatabase(path: path)   // opening it migrates
        let before = try db.listJobs(projectId: "p", limit: 10)
        #expect(before.count == 1)
        #expect(before[0].itemId == 7)
        #expect(abs(before[0].costUSD - 2.5) < 0.0001)
        try db.recordJob(projectId: "p", itemId: 0, kind: "diagnose", state: "succeeded", provider: "claude", model: "m", effort: nil, cwd: "/",
                         logPath: "/new.log", exitCode: 0, tokensIn: 1, tokensOut: 1, durationMs: 1, costUSD: 0.4)
        let all = try db.listJobs(projectId: "p", limit: 10)
        #expect(all.count == 2)
        #expect(abs(all.reduce(0) { $0 + $1.costUSD } - 2.9) < 0.0001)
        // Opening it again changes nothing.
        let again = try LabDatabase(path: path)
        #expect(try again.listJobs(projectId: "p", limit: 10).count == 2)
    }

    static let log = #"""
    {"type":"system","subtype":"init","cwd":"/work/tree","model":"claude-sonnet-5-5","tools":[]}
    {"type":"assistant","message":{"id":"m1","usage":{"input_tokens":10,"output_tokens":5,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}
    {"type":"result","subtype":"success","is_error":false,"duration_ms":52667,"result":"Xong.","total_cost_usd":0.25,"usage":{"input_tokens":10,"output_tokens":5,"cache_read_input_tokens":1000,"cache_creation_input_tokens":0}}
    """#

    @Test func lostCallsAreRebuiltFromTheirLogsOnce() throws {
        let root = Self.tempDir()
        let paths = LabPaths(rootDir: root)
        try paths.ensureDirectories()
        let db = try LabDatabase(path: ":memory:")
        try db.upsertProject(Self.project("my-lab"))
        func write(_ name: String, _ text: String) throws { try text.write(to: paths.logsDir.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        try write("job-my-lab-item0-implement-1796353410.log", Self.log)
        try write("job-my-lab-item0-diagnose-1796353148.log", Self.log.replacingOccurrences(of: "\"is_error\":false", with: "\"is_error\":true"))
        try write("job-my-lab-item0-diagnose-1796350000.log", #"{"type":"system","subtype":"init","model":"claude-sonnet-5-5"}"#)   // killed: no result
        try write("job-other-item0-diagnose-1796350000.log", Self.log)                                                                    // unknown project
        try write("job-my-lab-item12-implement-1796350001.log", Self.log)                                                                 // a ticket's: not ours
        try write("job-my-lab-item0-review-1796350002.log", #"{"type":"thread.started","thread_id":"x"}"#)                                 // another CLI

        #expect(JobBackfill.recoverTicketlessJobs(db: db, paths: paths) == 2)
        let jobs = try db.listJobs(projectId: "my-lab", limit: 10)
        #expect(jobs.count == 2)
        #expect(jobs.allSatisfy { $0.itemId == 0 && $0.model == "claude-sonnet-5-5" && $0.cwd == "/work/tree" })
        #expect(jobs.filter { $0.state == "failed" }.count == 1)
        let ok = try #require(jobs.first { $0.logPath.hasSuffix("implement-1796353410.log") })
        #expect(ok.durationMs == 52667)
        #expect(ok.tokensIn >= 10 && ok.tokensOut == 5)
        #expect(ok.costUSD > 0)
        #expect(ok.startedAt.hasPrefix("2026-12-"))

        // The second time (and a new call that already has its own row) adds nothing.
        #expect(JobBackfill.recoverTicketlessJobs(db: db, paths: paths) == 0)
        #expect(try db.listJobs(projectId: "my-lab", limit: 10).count == 2)
    }

    @Test func logNamesAreParsed() {
        #expect(JobBackfill.parseName("job-chess-learn-ai-item0-diagnose-1796350000.log")?.project == "chess-learn-ai")
        #expect(JobBackfill.parseName("job-my-lab-item0-implement-1796350000.log")?.role == "implement")
        #expect(JobBackfill.parseName("job-my-lab-item12-implement-1796350000.log") == nil)
        #expect(JobBackfill.parseName("tests-soulcore-item20-1.log") == nil)
    }

    /// `SOUL_LAB_LIVE_DB=<folder with lab.sqlite, logs/, models.json>` (a COPY of ~/.soul-lab): what the recovery would add.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SOUL_LAB_LIVE_DB"] != nil))
    func liveRecoveryOnACopy() throws {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SOUL_LAB_LIVE_DB"]!)
        let db = try LabDatabase(path: root.appendingPathComponent("lab.sqlite").path)
        let before = try db.listJobs(projectId: nil, limit: 100000).count
        let added = JobBackfill.recoverTicketlessJobs(db: db, paths: LabPaths(rootDir: root))
        let jobs = try db.listJobs(projectId: nil, limit: 100000)
        var perProject: [String: (Int, Double)] = [:]
        for j in jobs where j.itemId == 0 { perProject[j.projectId, default: (0, 0)].0 += 1; perProject[j.projectId, default: (0, 0)].1 += j.costUSD }
        print("LIVE before=\(before) added=\(added) after=\(jobs.count)")
        for (p, v) in perProject.sorted(by: { $0.key < $1.key }) { print("LIVE \(p): \(v.0) lượt, $\(String(format: "%.4f", v.1))") }
        #expect(jobs.count == before + added)
    }
}
