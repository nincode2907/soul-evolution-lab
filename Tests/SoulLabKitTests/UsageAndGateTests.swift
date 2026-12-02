import Foundation
import Testing
@testable import SoulLabKit

@Suite("Read-only DB, usage scan, review round, gate re-tests")
struct UsageAndGateTests {
    @Test("mysql-ro.cnf round-trips; the grant never includes `context`; passwords are random")
    func configAndGrants() {
        let c = MySQLClientConfig(user: "soullab_ro", password: "pw123", host: "127.0.0.1", port: 13306, database: "soulcore", composeDir: "/repo/soul-core")
        #expect(MySQLClientConfig.parse(c.fileText) == c)
        let sql = SoulDBSetup.grantSQL(database: "soulcore", password: "x")
        #expect(sql.contains("GRANT SELECT (id, conversation_id"))
        #expect(!sql.contains("context"))
        #expect(!sql.contains("GRANT ALL") && !sql.contains("INSERT") && !sql.contains("UPDATE"))
        #expect(SoulDBSetup.tables.allSatisfy { sql.contains("`soulcore`.\($0)") })
        #expect(SoulDBSetup.randomPassword() != SoulDBSetup.randomPassword())
        #expect(SoulDBSetup.randomPassword().count == 28)
    }

    @Test("Usage scan: flags, digest of every kept turn in time order, turns the owner left out are not sent, secrets masked")
    func scanAndDigest() {
        func turn(_ id: Int64, status: String = "completed", ms: Int = 4000, out: String = "ok") -> UsageTurn {
            UsageTurn(id: id, createdAt: Date(), input: "sếp hỏi \(id)", output: out, status: status, error: "", model: "gpt-6-luna", elapsedMs: ms)
        }
        var rejected = turn(3)
        rejected.memoryRejected = true
        rejected.memoryReason = "trích không nguyên văn"
        let turns = [turn(1), turn(2, status: "failed"), rejected, turn(4, ms: 45_000), turn(5, out: "key sk-1234567890abcdef12345 here")]
        let scan = UsageScan(from: Date().addingTimeInterval(-86_400), to: Date(), turns: turns, toolCounts: ["tra_cuu_web": 2])
        #expect(scan.issues.map(\.id) == [2, 3, 4])
        #expect(scan.successRate == 80)
        let d = scan.digest()
        // Every turn, flagged or not, in the order it happened (owner 02/12: the review judges quality, not only problems).
        let one = d.range(of: "### Lượt 1 ")!.lowerBound, two = d.range(of: "### Lượt 2 ")!.lowerBound
        #expect(one < two)
        #expect(d.contains("ký ức bị từ chối: trích không nguyên văn"))
        #expect(d.contains("chậm 45s"))
        #expect(!d.contains("sk-1234567890abcdef12345"))
        #expect(scan.digest(maxChars: 600).contains("còn"))
        let kept = scan.digest(excluding: [2, 4])
        #expect(!kept.contains("### Lượt 2 ") && !kept.contains("### Lượt 4 ") && kept.contains("### Lượt 3 "))
        #expect(kept.contains("sếp đã loại 2 lượt"))
    }

    @Test("Review answer: the json block is read, evidence given as strings still parses, commentary is the text before it")
    func proposals() {
        let answer = """
        Nhìn chung Soul trả lời tốt, nhưng hay trích sai ký ức.

        ```json
        [{"title": "Trích ký ức nguyên văn", "problem": "3 lượt bị từ chối", "evidence": ["Lượt 12", 15], "gate": "Ký ức động", "fix": "kiểm câu trích", "kind": "fix"},
         {"title": "Bớt chậm", "problem": "p95 50s", "evidence": [20], "gate": "Độ tin cậy", "fix": "cắt ngữ cảnh", "kind": "capability"}]
        ```
        """
        let list = UsageReview.parseProposals(answer)
        #expect(list.count == 2)
        #expect(list[0].evidence == [12, 15])     // «Lượt 12» and 15 in one list
        #expect(list[1].itemKind == .capability)
        #expect(UsageReview.commentary(answer) == "Nhìn chung Soul trả lời tốt, nhưng hay trích sai ký ức.")
        #expect(UsageReview.parseProposals("không có json").isEmpty)
        let odd = UsageReview.parseProposals(#"[{"title": "x", "evidence": [7, null, {"a": 1}, 9]}]"#)
        #expect(odd.first?.evidence == [7])
        let prompt = UsageReview.prompt(digest: "DIGEST", gates: [], level: 3)
        #expect(prompt.contains("DIGEST") && prompt.contains("```json"))
    }

    @Test("Gates: which ones a test can move, and the verdict against the threshold")
    func gateVerdicts() {
        #expect(LevelTracking.testSuite(forGate: "Bộ 20 việc đơn") == "base-suite-v1")
        #expect(LevelTracking.testSuite(forGate: "Ký ức động") == "memory-proposal-suite-v1")
        #expect(LevelTracking.testSuite(forGate: "Độ tin cậy") == nil)
        #expect(LevelTracking.untestableReason(forGate: "Công cụ làm việc thật").contains("sếp tự dùng"))
        let base = BaseSuiteRun(phase: "before", commit: "a", score: 19, total: 20, perCase: [:], resultPath: "", recordedAt: "2026-12-02T01:00:00Z", suite: "base-suite-v1")
        #expect(LevelTracking.verdict(gateName: "Bộ 20 việc đơn", run: base).met == true)
        let low = BaseSuiteRun(phase: "before", commit: "a", score: 17, total: 20, perCase: [:], resultPath: "", recordedAt: "", suite: "base-suite-v1")
        #expect(LevelTracking.verdict(gateName: "Bộ 20 việc đơn", run: low).met == false)
        var detail = RunDetail()
        detail.summaryLines = ["từ chối oan 1/36 (2,8%) · nhận nhầm 2/11 · nội dung sai 0"]
        let mem = BaseSuiteRun(phase: "before", commit: "a", score: 40, total: 47, perCase: [:], resultPath: "", recordedAt: "", suite: "memory-proposal-suite-v1", detail: detail)
        let v = LevelTracking.verdict(gateName: "Ký ức động", run: mem)
        #expect(v.met == true && v.line.contains("dưới 5%"))
    }

    @Test("Soul's model: --model goes into every chunk and into the plan's hash; the .env model comes first")
    func soulModel() throws {
        let suite = SuiteInfo(id: "base-suite-v1", file: "base-suite-v1.json", script: .base, taskIds: ["A", "B"], declaredStatus: nil, criteriaChanges: [], purpose: "", created: "")
        #expect(SuiteRegistry.chunkArguments(suite: suite, taskIds: ["A", "B"], allTaskCount: 2, repeatCount: 1, model: "claude-sonnet-5-5").args.first == "--model=claude-sonnet-5-5")
        #expect(!SuiteRegistry.chunkArguments(suite: suite, taskIds: ["A", "B"], allTaskCount: 2, repeatCount: 1).args.contains { $0.hasPrefix("--model") })
        let project = Project(id: "p", name: "P", repoPath: "/tmp/p")
        let item = ImprovementItem(id: 1, projectId: "p", slug: "t", title: "t", summary: "", kind: .eval, state: .draft, createdAt: "", updatedAt: "")
        let a = try MeasurementPlanner.makePlan(project: project, item: item, phase: "before", commit: "c", requests: [SuiteRequest(suiteId: "base-suite-v1")], suites: [suite])
        let b = try MeasurementPlanner.makePlan(project: project, item: item, phase: "before", commit: "c", requests: [SuiteRequest(suiteId: "base-suite-v1")], suites: [suite], soulModel: "gpt-6.1-terra")
        #expect(a.planHash != b.planHash)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("env-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try "APP_KEY=secret\nSOUL_MODEL_ID=gpt-6-luna\nDB_ROOT_PASSWORD=x\n".write(to: dir.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        #expect(SoulModelCatalog.configuredModel(repoPath: dir.path) == "gpt-6-luna")
        #expect(SoulDBSetup.envValue("DB_ROOT_PASSWORD", repoPath: dir.path) == "x")
    }
}
