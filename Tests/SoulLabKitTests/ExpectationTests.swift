import Foundation
import Testing
@testable import SoulLabKit

@Suite("Expectations re-test, judge flags, turn detail parsing")
struct ExpectationTests {
    static let spec = ExpectationSpec(
        expectations: ["Trả lời đúng giờ hiện tại", "Xưng em gọi sếp"],
        tests: [ExpectationTest(turnId: 701, context: ["chào em"], input: "mấy giờ rồi em", oldAnswer: "Em không biết ạ", at: "2026-12-01T03:00:00Z")]
    )

    @Test("The temporary suite: one task per message with its context first, expectations as the rubric, base fixture copied")
    func buildSuite() throws {
        let base = #"{"suite":"base-suite-v1","clock":"2026-11-20T10:00:00+07:00","check_schema":{"must":"x"},"default_checks":{"status":"completed"},"fixture":{"soul_name":"Soul","memories":[]}}"#
        let data = try Expectations.buildSuite(itemId: 9, title: "Trả lời giờ", spec: Self.spec, baseSuite: Data(base.utf8))
        let s = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(s["suite"] as? String == "lab-expect-item9")
        #expect(s["clock"] as? String == "2026-12-01T03:00:00Z")
        #expect((s["fixture"] as? [String: Any])?["soul_name"] as? String == "Soul")
        let task = try #require((s["tasks"] as? [[String: Any]])?.first)
        #expect(task["id"] as? String == "T701")
        #expect((task["turns"] as? [[String: String]])?.map { $0["input"]! } == ["chào em", "mấy giờ rồi em"])
        #expect((task["rubric"] as? [String: Any])?["items"] as? [String] == Self.spec.expectations)
        // The lab can read it as a suite (so it can be planned like any other).
        #expect(SuiteRegistry.parse(data, file: Expectations.fileName(itemId: 9))?.taskIds == ["T701"])
    }

    @Test("Judge verdicts are read per task and mapped to the expectations; the judge flag goes into the command")
    func verdictsAndJudge() throws {
        let box = Sandbox()
        let path = box.root.appendingPathComponent("result.json")
        let json = #"{"suite":"lab-expect-item9","runs":[{"rows":[{"id":"T701","answer":"Bây giờ là 10 giờ ạ","pass":true,"judge":{"verdict":{"items":[{"id":1,"pass":true,"note":"đúng giờ"},{"id":2,"pass":false,"note":"thiếu gọi sếp"}],"overall":"fail","reason":"thiếu xưng hô"}}}]}]}"#
        try Data(json.utf8).write(to: path)
        var d = RunDetail()
        d.resultPaths = [path.path]
        let run = BaseSuiteRun(phase: "after", commit: "abc", score: 1, total: 1, perCase: [:], resultPath: path.path, recordedAt: "", suite: "lab-expect-item9", detail: d)
        let v = try #require(Expectations.verdicts(run: run, spec: Self.spec)["T701"])
        #expect(v.passed == false && v.answer == "Bây giờ là 10 giờ ạ")
        #expect(v.items.map(\.text) == Self.spec.expectations && v.items.map(\.pass) == [true, false])

        let suite = SuiteInfo(id: "lab-expect-item9", file: "lab-expect-item9.json", script: .base, taskIds: ["T701"], declaredStatus: "lab_temporary", criteriaChanges: [], purpose: "", created: "")
        let args = SuiteRegistry.chunkArguments(suite: suite, taskIds: ["T701"], allTaskCount: 1, repeatCount: 1, model: "gpt-6-luna", judgeModel: "claude-sonnet-5-5").args
        #expect(args.contains("--judge=on") && args.contains("--judge-model=claude-sonnet-5-5") && !args.contains("--judge=off"))
        #expect(args.contains("--suite=/app/eval/lab-expect-item9.json"))
    }

    @Test("Gate «Kỳ vọng»: off without expectations, pending until judged on the worktree head, waivable when some fail")
    func expectationGate() {
        let item = ImprovementItem(id: 9, projectId: "p", slug: "x", title: "t", summary: "", kind: .fix, state: .resultReady, createdAt: "", updatedAt: "")
        func check(_ e: ExpectationGateInput?) -> GateCheck {
            GateEvaluator.evaluate(GateContext(item: item, config: .soulCoreDefault, expectation: e)).checks.first { $0.id == "expect" }!
        }
        #expect(check(nil).status == .off && !check(nil).isBlocking)
        #expect(check(ExpectationGateInput(total: 2, passed: 0, judged: 0, commit: nil, worktreeHead: "abc")).status == .pending)
        #expect(check(ExpectationGateInput(total: 2, passed: 2, judged: 2, commit: "old", worktreeHead: "abc")).status == .pending)
        #expect(check(ExpectationGateInput(total: 2, passed: 2, judged: 2, commit: "abc", worktreeHead: "abc")).status == .pass)
        let partial = check(ExpectationGateInput(total: 2, passed: 1, judged: 2, commit: "abc", worktreeHead: "abc"))
        #expect(partial.status == .needsDecision && partial.isWaivable && partial.isBlocking)
    }

    /// Two issues share message 702; V2 is checked on 702 and 703.
    static let multi = ExpectationSpec(
        expectations: [],
        tests: [701, 702, 703].map { ExpectationTest(turnId: $0, context: [], input: "tin \($0)", oldAnswer: "", at: "2026-12-01T0\($0 - 700):00:00Z") },
        issues: [
            TicketIssue(title: "Trả lời giờ", problem: "sai giờ", evidence: [701, 702], expectations: ["Đúng giờ", "Ngắn gọn"]),
            TicketIssue(title: "Xưng hô", problem: "xưng tôi", kind: "capability", evidence: [702, 703], expectations: ["Xưng em gọi sếp"]),
        ]
    )

    @Test("One ticket, several issues: each message is judged on the expectations of every issue it shows, results per issue")
    func severalIssues() throws {
        let spec = Self.multi
        #expect(spec.rubric(for: spec.tests[1]).map(\.issue) == [1, 1, 2])
        let base = #"{"suite":"base-suite-v1","fixture":{}}"#
        let suite = try #require(try JSONSerialization.jsonObject(with: try Expectations.buildSuite(itemId: 4, title: "x", spec: spec, baseSuite: Data(base.utf8))) as? [String: Any])
        let tasks = try #require(suite["tasks"] as? [[String: Any]])
        #expect(tasks.map { $0["id"] as? String } == ["T701", "T702", "T703"])
        #expect((tasks[1]["rubric"] as? [String: Any])?["items"] as? [String] == ["Đúng giờ", "Ngắn gọn", "Xưng em gọi sếp"])

        // 702 meets V1 but not V2; 703 meets V2; 701 meets V1.
        let box = Sandbox()
        let path = box.root.appendingPathComponent("result.json")
        func row(_ id: String, _ passes: [Bool]) -> String {
            let items = passes.enumerated().map { #"{"id":\#($0.offset + 1),"pass":\#($0.element)}"# }.joined(separator: ",")
            return #"{"id":"\#(id)","answer":"a","judge":{"verdict":{"items":[\#(items)],"overall":"\#(passes.allSatisfy { $0 } ? "pass" : "fail")"}}}"#
        }
        try Data(#"{"runs":[{"rows":[\#(row("T701", [true, true])),\#(row("T702", [true, true, false])),\#(row("T703", [true]))]}]}"#.utf8).write(to: path)
        var d = RunDetail()
        d.resultPaths = [path.path]
        let run = BaseSuiteRun(phase: "after", commit: "abc", score: 0, total: 3, perCase: [:], resultPath: path.path, recordedAt: "", suite: "lab-expect-item4", detail: d)
        let v = Expectations.verdicts(run: run, spec: spec)
        #expect(v["T702"]?.items.map(\.issue) == [1, 1, 2])
        let r = Expectations.issueResults(spec: spec, verdicts: v)
        #expect(r.map(\.passed) == [2, 1] && r.map(\.total) == [2, 2])
        #expect(Expectations.meets(spec.tests[1], spec: spec, verdict: v["T702"]) == false)

        // V2 moved to a later ticket: 702 now only answers for V1 (met), 703 is no longer sent.
        var moved = spec
        moved.issues[1].movedTo = 99
        #expect(moved.activeTests.map(\.turnId) == [701, 702])
        #expect(Expectations.meets(moved.tests[1], spec: moved, verdict: v["T702"]) == true)
        #expect(moved.rubric(for: moved.tests[1]).count == 3)   // numbering of older runs stays readable

        let summary = TicketIssue.summary(spec.issues)
        #expect(summary.contains("Ticket gộp 2 vấn đề") && summary.contains("### V1. Trả lời giờ") && summary.contains("### V2. Xưng hô"))
        #expect(TicketIssue.summary(moved.issues).contains("V2 → #99") && !TicketIssue.summary(moved.issues).contains("### V2"))
        #expect(!TicketIssue.summary([spec.issues[0]]).contains("Ticket gộp"))

        // A first-version spec still reads as one issue.
        let old = try JSONDecoder().decode(ExpectationSpec.self, from: try JSONEncoder().encode(Self.spec))
        #expect(old.issues.isEmpty && old.numberedIssues.count == 1 && old.activeTests.count == 1)
    }

    @Test("Gate «Kỳ vọng» names the issues not met; a ticket with nothing left to test is not concerned")
    func gateNamesIssues() {
        let item = ImprovementItem(id: 4, projectId: "p", slug: "x", title: "t", summary: "", kind: .fix, state: .resultReady, createdAt: "", updatedAt: "")
        func check(_ e: ExpectationGateInput) -> GateCheck {
            GateEvaluator.evaluate(GateContext(item: item, config: .soulCoreDefault, expectation: e)).checks.first { $0.id == "expect" }!
        }
        let c = check(ExpectationGateInput(total: 3, passed: 2, judged: 3, commit: "abc", worktreeHead: "abc", unmetIssues: ["V2 Xưng hô: 1/2 tin đạt"]))
        #expect(c.status == .needsDecision && c.detail.contains("V2 Xưng hô") && c.detail.contains("tách"))
        #expect(check(ExpectationGateInput(total: 0, passed: 0, judged: 0, commit: nil, worktreeHead: "abc")).status == .off)
    }

    @Test("Turn detail: timings flattened to steps, tool arguments in one readable line")
    func turnDetailParsing() {
        let t = TurnDetail.parseTimings(#"{"understand":812,"chat":{"model":2400,"first_token":900},"ok":true}"#)
        #expect(t.map(\.step) == ["chat.first_token", "chat.model", "understand"] && t.map(\.ms) == [900, 2400, 812])
        #expect(TurnDetail.argsLine(#"{"query":"giá vàng hôm nay","topic":"tài chính","extra":1}"#) == "topic: tài chính · query: giá vàng hôm nay")
        #expect(TurnDetail.argsLine("not json").hasPrefix("not json"))
    }
}
