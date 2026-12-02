import Foundation

// MARK: - «Test lại kỳ vọng»: the owner's real messages of a ticket, sent again to Soul and judged against what was expected

/// One real message to send again, with the owner's messages just before it in the same conversation (Soul answers them again
/// first, so the context is rebuilt) and the answer Soul gave in real use.
public struct ExpectationTest: Codable, Equatable, Sendable, Identifiable {
    public let turnId: Int64
    public let context: [String]
    public let input: String
    public let oldAnswer: String
    public let at: String

    public var id: Int64 { turnId }

    public init(turnId: Int64, context: [String], input: String, oldAnswer: String, at: String) {
        self.turnId = turnId; self.context = context; self.input = input; self.oldAnswer = oldAnswer; self.at = at
    }
}

/// One issue of a ticket (owner 02/12/2026: one improvement round handles several issues in one ticket, one worktree).
public struct TicketIssue: Codable, Equatable, Sendable {
    public var title: String
    public var problem: String
    public var fix: String
    public var gate: String
    public var kind: String
    /// Turn ids of the real chats that show the issue.
    public var evidence: [Int64]
    /// «- Lượt 12: Sếp: … → Soul: …» lines, for the description.
    public var evidenceNotes: [String]
    public var expectations: [String]
    /// Set when the owner moved the issue to a later ticket («Tách ra ticket sau»).
    public var movedTo: Int64?

    public init(title: String, problem: String, fix: String = "", gate: String = "", kind: String = "fix", evidence: [Int64] = [],
                evidenceNotes: [String] = [], expectations: [String] = [], movedTo: Int64? = nil) {
        self.title = title; self.problem = problem; self.fix = fix; self.gate = gate; self.kind = kind
        self.evidence = evidence; self.evidenceNotes = evidenceNotes; self.expectations = expectations; self.movedTo = movedTo
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        problem = (try? c.decode(String.self, forKey: .problem)) ?? ""
        fix = (try? c.decode(String.self, forKey: .fix)) ?? ""
        gate = (try? c.decode(String.self, forKey: .gate)) ?? ""
        kind = (try? c.decode(String.self, forKey: .kind)) ?? "fix"
        evidence = (try? c.decode([Int64].self, forKey: .evidence)) ?? []
        evidenceNotes = (try? c.decode([String].self, forKey: .evidenceNotes)) ?? []
        expectations = (try? c.decode([String].self, forKey: .expectations)) ?? []
        movedTo = try? c.decode(Int64.self, forKey: .movedTo)
    }

    public var itemKind: ItemKind { ItemKind(rawValue: kind) ?? .fix }
    public var active: Bool { movedTo == nil }

    /// Markdown of one issue, as written in the ticket's description.
    public func markdown(heading: String?) -> String {
        var parts: [String] = []
        if let heading { parts.append("### \(heading)") }
        if !problem.isEmpty { parts.append("**Vấn đề:** \(problem)") }
        if !fix.isEmpty { parts.append("**Hướng sửa:** \(fix)") }
        if !gate.isEmpty { parts.append("**Cửa:** \(gate)") }
        if !expectations.isEmpty { parts.append("**Kỳ vọng:**\n" + expectations.map { "- \($0)" }.joined(separator: "\n")) }
        let ev = evidenceNotes.isEmpty ? evidence.map { "- Lượt \($0)" } : evidenceNotes
        if !ev.isEmpty { parts.append("**Bằng chứng (lượt chat thật):**\n" + ev.joined(separator: "\n")) }
        return parts.joined(separator: "\n\n")
    }

    /// Description of a ticket: one issue as before; several as numbered sections the plan has to cover one by one.
    public static func summary(_ issues: [TicketIssue]) -> String {
        let active = issues.enumerated().filter { $0.element.active }
        if active.count == 1, issues.count == 1 { return issues[0].markdown(heading: nil) }
        var out = ["**Ticket gộp \(active.count) vấn đề.** Kế hoạch phải xử lý từng vấn đề (ghi rõ V1, V2…), nói chỗ các thay đổi đụng nhau, và đo chung một lần."]
        for (i, issue) in active { out.append(issue.markdown(heading: "V\(i + 1). \(issue.title)")) }
        let moved = issues.enumerated().filter { !$0.element.active }
        if !moved.isEmpty {
            out.append("_Đã tách sang ticket sau: " + moved.map { "V\($0.offset + 1) → #\($0.element.movedTo ?? 0)" }.joined(separator: ", ") + "._")
        }
        return out.joined(separator: "\n\n")
    }
}

/// Saved with a ticket made from a review round: its issues, what a good answer must do, and which messages to test it on.
/// A ticket of the first version has no `issues`: its `expectations` hold for every test.
public struct ExpectationSpec: Codable, Equatable, Sendable {
    public let expectations: [String]
    public let tests: [ExpectationTest]
    public var issues: [TicketIssue]

    public init(expectations: [String], tests: [ExpectationTest], issues: [TicketIssue] = []) {
        self.expectations = expectations
        self.tests = tests
        self.issues = issues
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        expectations = (try? c.decode([String].self, forKey: .expectations)) ?? []
        tests = (try? c.decode([ExpectationTest].self, forKey: .tests)) ?? []
        issues = (try? c.decode([TicketIssue].self, forKey: .issues)) ?? []
    }

    /// Issues numbered from 1 (moved ones keep their number). A first-version spec is one issue.
    public var numberedIssues: [(number: Int, issue: TicketIssue)] {
        if issues.isEmpty {
            return [(1, TicketIssue(title: "", problem: "", evidence: tests.map(\.turnId), expectations: expectations))]
        }
        return issues.enumerated().map { ($0.offset + 1, $0.element) }
    }

    /// The judge's rubric of one message: the expectations of every issue it is evidence for, in issue order. Moved issues stay
    /// in it so the numbering of a run made before the move still reads right; they are left out when results are counted.
    public func rubric(for test: ExpectationTest) -> [(issue: Int, text: String)] {
        numberedIssues.filter { $0.issue.evidence.contains(test.turnId) }.flatMap { n in n.issue.expectations.map { (n.number, $0) } }
    }

    /// Messages that still test at least one issue of this ticket.
    public var activeTests: [ExpectationTest] {
        tests.filter { t in numberedIssues.contains { $0.issue.active && $0.issue.evidence.contains(t.turnId) && !$0.issue.expectations.isEmpty } }
    }

    public func tests(ofIssue number: Int) -> [ExpectationTest] {
        guard let n = numberedIssues.first(where: { $0.number == number }) else { return [] }
        return tests.filter { n.issue.evidence.contains($0.turnId) }
    }
}

/// One expectation of one issue, as the judge marked it.
public struct ExpectationItemVerdict: Equatable, Sendable {
    public let issue: Int
    public let text: String
    public let pass: Bool
    public let note: String
}

/// What the judge said about one message in one run.
public struct ExpectationVerdict: Equatable, Sendable {
    public let taskId: String
    public let answer: String
    /// The judge's overall verdict on the whole rubric (nil: not judged).
    public let passed: Bool?
    public let items: [ExpectationItemVerdict]
    public let reason: String
    public let error: String?

    /// Whether the answer meets every expectation of the given issues (nil: not judged). A missing expectation counts as not met.
    public func meets(issues: [(number: Int, expectations: Int)]) -> Bool? {
        guard passed != nil else { return nil }
        for i in issues {
            let mine = items.filter { $0.issue == i.number }
            if mine.count < i.expectations || mine.contains(where: { !$0.pass }) { return false }
        }
        return true
    }
}

/// How one issue fared in one run.
public struct IssueResult: Equatable, Sendable {
    public let number: Int
    public let total: Int
    public let judged: Int
    public let passed: Int
}

public enum Expectations {
    public static let recordKind = "expectation_spec"
    /// Nothing of these files may ever be committed: they carry the owner's real messages.
    public static let filePattern = "eval/lab-expect-*.json"

    public static func suiteId(itemId: Int64) -> String { "lab-expect-item\(itemId)" }
    public static func fileName(itemId: Int64) -> String { "\(suiteId(itemId: itemId)).json" }
    public static func taskId(_ test: ExpectationTest) -> String { "T\(test.turnId)" }

    public static func save(db: LabDatabase, projectId: String, itemId: Int64, _ spec: ExpectationSpec) throws {
        _ = try db.appendRecord(projectId: projectId, itemId: itemId, kind: recordKind,
                                payloadJSON: String(data: try JSONEncoder().encode(spec), encoding: .utf8) ?? "{}")
    }

    public static func spec(db: LabDatabase, itemId: Int64) -> ExpectationSpec? {
        guard let r = (try? db.records(kind: recordKind, itemId: itemId))?.last else { return nil }
        return try? JSONDecoder().decode(ExpectationSpec.self, from: Data(r.payloadJSON.utf8))
    }

    /// A suite in the format of `scripts/eval/base-suite.php`: one task per message, its context replayed first, no hard checks
    /// (a completed answer counts), the expectations as the judge's rubric. The fixture (synthetic memories, persona) and the
    /// check schema are copied from the project's base suite, which the script needs; the clock is the time of the first message.
    public static func buildSuite(itemId: Int64, title: String, spec: ExpectationSpec, baseSuite: Data) throws -> Data {
        guard let base = try JSONSerialization.jsonObject(with: baseSuite) as? [String: Any] else {
            throw LabDBError.execFailed("Không đọc được eval/base-suite-v1.json để lấy fixture.")
        }
        let tasks: [[String: Any]] = spec.activeTests.map { t in
            [
                "id": taskId(t),
                "ability": String(title.prefix(120)),
                "setup": ["web": "real"],
                "turns": (t.context + [t.input]).map { ["input": $0] },
                "checks": [String: Any](),
                "rubric": ["items": spec.rubric(for: t).map(\.text)],
            ]
        }
        var suite: [String: Any] = [
            "suite": suiteId(itemId: itemId),
            "version": 1,
            "created": ISO8601DateFormatter().string(from: Date()),
            "status": "lab_temporary",
            "purpose": "My Lab: test lại kỳ vọng của ticket #\(itemId) trên tin nhắn thật của sếp.",
            "privacy": "Tin nhắn thật của sếp. File tạm của My Lab, xoá ngay sau khi đo, không bao giờ commit.",
            "clock": spec.activeTests.first?.at ?? (base["clock"] as? String ?? ""),
            "scoring": "Đạt khi Soul trả lời xong; kỳ vọng do người chấm (khác model) kiểm từng ý.",
            "tasks": tasks,
        ]
        for key in ["check_schema", "default_checks", "fixture"] { if let v = base[key] { suite[key] = v } }
        return try JSONSerialization.data(withJSONObject: suite, options: [.prettyPrinted, .sortedKeys])
    }

    /// Writes the suite into `eval/` of each code root (main repo, worktree) and makes sure git ignores it locally.
    public static func writeSuite(_ data: Data, itemId: Int64, roots: [String], repoPath: String) throws {
        for root in Set(roots) {
            let dir = (root as NSString).appendingPathComponent("eval")
            guard FileManager.default.fileExists(atPath: dir) else { continue }
            try data.write(to: URL(fileURLWithPath: (dir as NSString).appendingPathComponent(fileName(itemId: itemId))))
        }
        ignoreLocally(repoPath: repoPath)
    }

    public static func removeSuite(itemId: Int64, roots: [String]) {
        for root in Set(roots) {
            try? FileManager.default.removeItem(atPath: ((root as NSString).appendingPathComponent("eval") as NSString).appendingPathComponent(fileName(itemId: itemId)))
        }
    }

    /// `.git/info/exclude` is local to this machine (never pushed) and shared by every worktree of the repo.
    static func ignoreLocally(repoPath: String) {
        guard let git = GitInspector.gitBinary(),
              let out = try? ProcessRunner.run(executable: git, arguments: ["-C", repoPath, "rev-parse", "--git-common-dir"], timeoutSeconds: 10),
              out.exitCode == 0 else { return }
        var dir = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if !dir.hasPrefix("/") { dir = (repoPath as NSString).appendingPathComponent(dir) }
        let exclude = ((dir as NSString).appendingPathComponent("info") as NSString).appendingPathComponent("exclude")
        let current = (try? String(contentsOfFile: exclude, encoding: .utf8)) ?? ""
        guard !current.contains(filePattern) else { return }
        try? FileManager.default.createDirectory(atPath: (exclude as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? (current + (current.hasSuffix("\n") || current.isEmpty ? "" : "\n") + "# My Lab: bộ đo tạm chứa tin nhắn thật, không commit\n\(filePattern)\n")
            .write(toFile: exclude, atomically: true, encoding: .utf8)
    }

    /// The judge's verdict per task, read from the run's `result.json` files (the last repeat wins). Item n of a task is
    /// expectation n of that message's rubric.
    public static func verdicts(run: BaseSuiteRun, spec: ExpectationSpec) -> [String: ExpectationVerdict] {
        var rubrics: [String: [(issue: Int, text: String)]] = [:]
        for t in spec.tests { rubrics[taskId(t)] = spec.rubric(for: t) }
        var out: [String: ExpectationVerdict] = [:]
        for path in run.detail?.resultPaths ?? [] {
            guard let data = FileManager.default.contents(atPath: path),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let runs = (root["runs"] as? [[String: Any]]) ?? [["rows": root["rows"] ?? []]]
            for r in runs {
                for row in (r["rows"] as? [[String: Any]]) ?? [] {
                    guard let id = row["id"] as? String else { continue }
                    let rubric = rubrics[id] ?? []
                    let answer = (row["answer"] as? String) ?? ""
                    let judge = row["judge"] as? [String: Any]
                    let verdict = judge?["verdict"] as? [String: Any]
                    let items: [ExpectationItemVerdict] = ((verdict?["items"] as? [[String: Any]]) ?? []).compactMap { it in
                        let n = (it["id"] as? Int) ?? Int((it["id"] as? String) ?? "") ?? 0
                        guard n >= 1 else { return nil }
                        let r = n <= rubric.count ? rubric[n - 1] : (issue: 0, text: "ý \(n)")
                        return ExpectationItemVerdict(issue: r.issue, text: r.text, pass: (it["pass"] as? Bool) ?? false, note: (it["note"] as? String) ?? "")
                    }
                    let overall = (verdict?["overall"] as? String).map { $0.lowercased() == "pass" }
                    let error = (judge?["error"] as? String) ?? (judge?["skipped"] as? String) ?? (judge == nil ? "chưa có người chấm" : nil)
                    out[id] = ExpectationVerdict(taskId: id, answer: answer, passed: overall, items: items,
                                                 reason: (verdict?["reason"] as? String) ?? "", error: overall == nil ? error : nil)
                }
            }
        }
        return out
    }

    /// Whether a message meets the expectations of the issues still in the ticket (nil: not judged).
    public static func meets(_ test: ExpectationTest, spec: ExpectationSpec, verdict: ExpectationVerdict?) -> Bool? {
        guard let verdict else { return nil }
        let issues = spec.numberedIssues.filter { $0.issue.active && $0.issue.evidence.contains(test.turnId) && !$0.issue.expectations.isEmpty }
        return verdict.meets(issues: issues.map { ($0.number, $0.issue.expectations.count) })
    }

    /// Per issue: how many of its messages met its expectations in a run.
    public static func issueResults(spec: ExpectationSpec, verdicts: [String: ExpectationVerdict]) -> [IssueResult] {
        spec.numberedIssues.map { n in
            let tests = spec.tests.filter { n.issue.evidence.contains($0.turnId) }
            let marks = tests.map { t in verdicts[taskId(t)]?.meets(issues: [(n.number, n.issue.expectations.count)]) }
            return IssueResult(number: n.number, total: tests.count, judged: marks.filter { $0 != nil }.count, passed: marks.filter { $0 == true }.count)
        }
    }
}
