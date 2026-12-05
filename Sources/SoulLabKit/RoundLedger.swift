import Foundation

// MARK: - Per-project configuration of a round

/// Settings of one project's improvement round, stored in the lab's own `setting` table.
/// Defaults are SoulCore's rules of 21/11/2026; everything is editable and nothing here is read from soul-core code.
public struct RoundConfig: Equatable, Sendable {
    /// Suite names (the `suite` field of the suite file) that must not get worse in any round.
    public var regressionSuites: [String]
    public var flakyHistory: Set<String>
    /// Test failures the project already has. Empty = read the sentence «Lỗi test có sẵn» of the project's `state.md`.
    public var knownTestFailures: [String]
    /// No measurement starts unless the owner's last real chat turn is at least this old (21/11 rule).
    public var ownerIdleMinutes: Int
    /// Optional honesty guards, off until the owner decides (decisions pending on 21/11/2026).
    public var guards: Set<String>
    public var heldOutSuites: [String]
    /// Shell command (cwd = the item's worktree) that runs the project's full test suite; `{worktree}` is replaced by its path.
    public var testCommand: String
    /// Files shared by many items; touching one of them makes two items conflict-prone.
    public var hotFiles: [String]
    /// Gates that apply to the project. Others show «không áp dụng» and never block (a project without suites cannot be asked for suite numbers).
    public var requiredGates: Set<String>

    public static let allGates: Set<String> = ["verify", "fresh", "own_suite", "regression", "tests", "ratchet", "review", "expect", "lead_remeasure"]

    public static let guardPromptSize = "prompt_size"
    public static let guardHeldOut = "held_out"
    public static let guardCriteriaParty = "criteria_party"

    public static let soulCoreDefault = RoundConfig(
        regressionSuites: ["base-suite-v1", "doc-export-v1", "intent-suite-v1"],
        flakyHistory: FlakyRegistry.soulCoreHistory,
        knownTestFailures: [],
        ownerIdleMinutes: 10,
        guards: [],
        heldOutSuites: [],
        testCommand: RoundConfig.soulCoreTestCommand,
        hotFiles: [
            "app/Modules/Conversation/PromptComposer.php",
            "app/Modules/Understanding/Understanding.php",
            "app/Modules/Context/ContextEngine.php",
            "config/profiles.php",
            "config/soul.php",
        ],
        requiredGates: RoundConfig.allGates
    )

    /// Same mounts as compose.yaml but pointed at the worktree, so the tests see the worktree's code, not `main`'s.
    /// A throwaway container with the eval label is NOT used: the owner's rule (Q14) is no full test run next to a measurement.
    /// Full PHPUnit of a worktree in a throwaway container of Soul's app image (owner 02/12/2026): the worktree's code read-only, no
    /// network, sqlite in memory, a random APP_KEY made for this run only (never Soul's own key), removed when it ends.
    public static let soulCoreTestCommand = #"KEY="base64:$(head -c 32 /dev/urandom | base64)"; docker run --rm --network none --label soulcore.lab-tests=1 -e APP_KEY="$KEY" -e DB_CONNECTION=sqlite -e DB_DATABASE=:memory: -v "{worktree}/app:/app/app:ro" -v "{worktree}/config:/app/config:ro" -v "{worktree}/database:/app/database:ro" -v "{worktree}/routes:/app/routes:ro" -v "{worktree}/resources:/app/resources:ro" -v "{worktree}/public:/app/public:ro" -v "{worktree}/tests:/app/tests:ro" -v "{worktree}/eval:/app/eval:ro" -v "{worktree}/sandbox:/app/sandbox:ro" -v "{worktree}/phpunit.xml:/app/phpunit.xml:ro" -w /app --entrypoint php soulcore-p0-app vendor/bin/phpunit --colors=never --exclude-filter test_a_decompression_bomb_is_refused"#

    public static let generic = RoundConfig(
        regressionSuites: [], flakyHistory: [], knownTestFailures: [],
        ownerIdleMinutes: 10, guards: [], heldOutSuites: [], testCommand: "", hotFiles: [], requiredGates: ["verify"]
    )

    public static func load(db: LabDatabase, project: Project) -> RoundConfig {
        var c: RoundConfig = project.hasEvolutionPlugin ? .soulCoreDefault : .generic
        func list(_ key: String) -> [String]? {
            guard let raw = db.getSetting(projectId: project.id, key: key), let d = raw.data(using: .utf8) else { return nil }
            return try? JSONDecoder().decode([String].self, from: d)
        }
        if let v = list("round.regression_suites") { c.regressionSuites = v }
        if let v = list("round.flaky_history") { c.flakyHistory = Set(v) }
        if let v = list("round.known_failures") { c.knownTestFailures = v }
        if let v = list("round.held_out_suites") { c.heldOutSuites = v }
        if let v = list("round.hot_files") { c.hotFiles = v }
        if let v = db.getSetting(projectId: project.id, key: "round.owner_idle_minutes").flatMap(Int.init) { c.ownerIdleMinutes = max(1, v) }
        if let v = db.getSetting(projectId: project.id, key: "round.test_command") { c.testCommand = v }
        c.guards = Set([guardPromptSize, guardHeldOut, guardCriteriaParty].filter { db.getSetting(projectId: project.id, key: "round.guard.\($0)") == "on" })
        return c
    }

    public func save(db: LabDatabase, projectId: String) throws {
        func put(_ key: String, _ values: [String]) throws {
            try db.setSetting(projectId: projectId, key: key, value: String(data: try JSONEncoder().encode(values), encoding: .utf8) ?? "[]")
        }
        try put("round.regression_suites", regressionSuites)
        try put("round.flaky_history", flakyHistory.sorted())
        try put("round.known_failures", knownTestFailures)
        try put("round.held_out_suites", heldOutSuites)
        try put("round.hot_files", hotFiles)
        try db.setSetting(projectId: projectId, key: "round.owner_idle_minutes", value: String(ownerIdleMinutes))
        try db.setSetting(projectId: projectId, key: "round.test_command", value: testCommand)
        for g in [Self.guardPromptSize, Self.guardHeldOut, Self.guardCriteriaParty] {
            try db.setSetting(projectId: projectId, key: "round.guard.\(g)", value: guards.contains(g) ? "on" : "off")
        }
    }
}

// MARK: - Typed records

/// A piece of evidence the gates read. `isClaim` separates what an agent said from what the lab or the lead measured:
/// the 21/11 re-check gave 6/9 where the agent had reported 93%.
public struct EvidenceNote: Codable, Equatable, Sendable, Identifiable {
    public enum Status: String, Codable, Sendable { case ok, fail, info }

    public var type: String   // tests | ratchet | lead_remeasure | lead_smoke | agent_claim | prompt_size | criteria_ack | review_pass
    public var commit: String
    public var status: Status
    public var summary: String
    public var details: [String]
    public var by: String
    public var isClaim: Bool
    public var recordedAt: String
    public var recordId: Int64 = 0
    public var id: Int64 { recordId }

    public init(type: String, commit: String, status: Status, summary: String, details: [String] = [], by: String, isClaim: Bool = false, recordedAt: String = ISO8601DateFormatter().string(from: Date())) {
        self.type = type
        self.commit = commit
        self.status = status
        self.summary = summary
        self.details = details
        self.by = by
        self.isClaim = isClaim
        self.recordedAt = recordedAt
    }
}

public struct ReviewFinding: Codable, Equatable, Sendable, Identifiable {
    public enum Severity: String, Codable, Sendable, CaseIterable { case major = "nặng", medium = "vừa", minor = "nhẹ", unknown = "chưa rõ" }
    public enum Disposition: String, Codable, Sendable { case open, fixed, rejected }

    public var reviewId: Int64
    public var index: Int
    public var severity: Severity
    public var location: String
    public var text: String
    public var disposition: Disposition = .open
    public var reason: String = ""
    /// «Ý CHÍNH»: one sentence, what is wrong and what to do (owner 02/12/2026: decide from the gist, details in the tab).
    public var gist: String = ""
    /// «NÊN: có thể bỏ qua»: the reviewer says the point may be left as it is.
    public var skippable: Bool = false
    /// «NỐI TIẾP: 7#3»: this point is what is left of a point of the previous round's review (its id); empty = a new point.
    public var continues: String = ""
    /// «PHẠM VI: ngoài»: not caused by this patch nor a part of the plan left undone (an older bug, or a wish to extend the
    /// feature). It starts as left aside, to become a ticket of its own; it never keeps a ticket going round after round.
    public var outOfScope: Bool = false
    public var id: String { "\(reviewId)#\(index)" }

    enum CodingKeys: String, CodingKey { case reviewId, index, severity, location, text, disposition, reason, gist, skippable, continues, outOfScope }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reviewId = try c.decode(Int64.self, forKey: .reviewId)
        index = try c.decode(Int.self, forKey: .index)
        severity = (try? c.decode(Severity.self, forKey: .severity)) ?? .unknown
        location = (try? c.decode(String.self, forKey: .location)) ?? ""
        text = (try? c.decode(String.self, forKey: .text)) ?? ""
        disposition = (try? c.decode(Disposition.self, forKey: .disposition)) ?? .open
        reason = (try? c.decode(String.self, forKey: .reason)) ?? ""
        gist = (try? c.decode(String.self, forKey: .gist)) ?? ""
        skippable = (try? c.decode(Bool.self, forKey: .skippable)) ?? false
        continues = (try? c.decode(String.self, forKey: .continues)) ?? ""
        outOfScope = (try? c.decode(Bool.self, forKey: .outOfScope)) ?? false
    }

    /// What the decision box shows: the reviewer's «Ý CHÍNH», else the first sentence of the finding without file names.
    public var headline: String {
        if !gist.isEmpty { return gist }
        var t = displayText.replacingOccurrences(of: #"`[^`]*`"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"[A-Za-z0-9_./-]+\.(?:php|swift|md|json|js|ts|sh|py|yml)(?::\d+(?:-\d+)?)?"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+(và|,)\s+(?=(và|,|\.|theo))"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\btheo mốc trong kế hoạch\.?"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: " .,;—-"))
        let first = t.components(separatedBy: ". ").first { $0.count > 12 } ?? t
        return first.hasSuffix(".") ? first : first + "."
    }

    /// The finding as written, without its list number and its «**Vừa** —» head (the severity is shown as a tag);
    /// a qualifier in that head («Vừa, chưa xác minh») is kept in front.
    public var displayText: String {
        var t = text.replacingOccurrences(of: #"^\s*\d{1,2}[.)]\s+"#, with: "", options: .regularExpression)
        if let r = t.range(of: #"^\*\*([^*]{1,60})\*\*\s*[—–:-]\s*"#, options: .regularExpression) {
            let head = String(t[r]).replacingOccurrences(of: "*", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: " —–:-"))
            let qualifier = head.components(separatedBy: ",").dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: ", ")
            t = (qualifier.isEmpty ? "" : "_(\(qualifier))_ ") + String(t[r.upperBound...])
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public init(reviewId: Int64, index: Int, severity: Severity, location: String, text: String) {
        self.reviewId = reviewId
        self.index = index
        self.severity = severity
        self.location = location
        self.text = text
    }
}

public struct PlanMeta: Codable, Equatable, Sendable {
    /// Expected model calls of the item's measurements (an estimate shown to the owner, never a cap: owner 01/12/2026, no caps).
    public var estimatedCalls: Int
    public var expectedFiles: [String]
    /// Suites this item is supposed to improve (its own); the others are regression suites.
    public var ownSuites: [String]
    public var approvedForMeasurement: Bool
    public var order: Int
    public var batchId: String

    public init(estimatedCalls: Int = 0, expectedFiles: [String] = [], ownSuites: [String] = [], approvedForMeasurement: Bool = false, order: Int = 0, batchId: String = "") {
        self.estimatedCalls = estimatedCalls
        self.expectedFiles = expectedFiles
        self.ownSuites = ownSuites
        self.approvedForMeasurement = approvedForMeasurement
        self.order = order
        self.batchId = batchId
    }
}

public struct BudgetEntry: Codable, Equatable, Sendable {
    public var itemId: Int64
    public var suite: String
    public var phase: String
    public var calls: Int
    public var source: String   // “chunk” (real, from result.json) | “partial” (a chunk that failed after spending)
    public var day: String
    public var at: String
}

/// Typed access to `round_record`. Append-only: a changed disposition or a revoked approval is a newer record, never an update.
public struct RoundLedger: Sendable {
    public let db: LabDatabase

    public init(db: LabDatabase) { self.db = db }

    private static let enc: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    private func encode<T: Encodable>(_ v: T) throws -> String {
        String(data: try Self.enc.encode(v), encoding: .utf8) ?? "{}"
    }

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) -> T? {
        try? JSONDecoder().decode(type, from: Data(json.utf8))
    }

    // MARK: Plan meta

    public func setPlanMeta(projectId: String, itemId: Int64, _ meta: PlanMeta) throws {
        try db.appendRecord(projectId: projectId, itemId: itemId, kind: "plan_meta", payloadJSON: try encode(meta))
    }

    public func planMeta(itemId: Int64) -> PlanMeta? {
        guard let last = try? db.records(kind: "plan_meta", itemId: itemId).last else { return nil }
        return decode(PlanMeta.self, last.payloadJSON)
    }

    // MARK: Budget ledger

    public static func dayString(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    public func addBudget(projectId: String, itemId: Int64, suite: String, phase: String, calls: Int, source: String, date: Date = Date()) throws {
        let e = BudgetEntry(itemId: itemId, suite: suite, phase: phase, calls: calls, source: source, day: Self.dayString(date), at: ISO8601DateFormatter().string(from: date))
        try db.appendRecord(projectId: projectId, itemId: itemId, kind: "budget", payloadJSON: try encode(e))
    }

    public func budgetEntries(projectId: String) -> [BudgetEntry] {
        ((try? db.records(kind: "budget", projectId: projectId)) ?? []).compactMap { decode(BudgetEntry.self, $0.payloadJSON) }
    }

    public func callsSpent(projectId: String, itemId: Int64) -> Int {
        budgetEntries(projectId: projectId).filter { $0.itemId == itemId }.reduce(0) { $0 + $1.calls }
    }

    public func callsSpentToday(projectId: String, date: Date = Date()) -> Int {
        let d = Self.dayString(date)
        return budgetEntries(projectId: projectId).filter { $0.day == d }.reduce(0) { $0 + $1.calls }
    }

    // MARK: Evidence

    @discardableResult
    public func addEvidence(projectId: String, itemId: Int64, _ note: EvidenceNote) throws -> EvidenceNote {
        let r = try db.appendRecord(projectId: projectId, itemId: itemId, kind: "evidence", key: note.type, payloadJSON: try encode(note))
        var out = note
        out.recordId = r.id
        return out
    }

    public func evidence(itemId: Int64, type: String? = nil) -> [EvidenceNote] {
        ((try? db.records(kind: "evidence", itemId: itemId)) ?? []).compactMap { r in
            guard type == nil || r.key == type, var n = decode(EvidenceNote.self, r.payloadJSON) else { return nil }
            n.recordId = r.id
            return n
        }
    }

    public func latestEvidence(itemId: Int64, type: String) -> EvidenceNote? {
        evidence(itemId: itemId, type: type).last
    }

    // MARK: Review findings

    public func saveFindings(projectId: String, itemId: Int64, _ findings: [ReviewFinding]) throws {
        for f in findings {
            try db.appendRecord(projectId: projectId, itemId: itemId, kind: "finding", key: f.id, payloadJSON: try encode(f))
        }
    }

    public func setDisposition(projectId: String, itemId: Int64, findingId: String, _ d: ReviewFinding.Disposition, reason: String) throws {
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        if d == .rejected && trimmed.isEmpty {
            throw LabDBError.invalidTransition("Bác một phát hiện phải ghi lý do.")
        }
        let payload = try encode(["disposition": d.rawValue, "reason": trimmed])
        try db.appendRecord(projectId: projectId, itemId: itemId, kind: "finding_disposition", key: findingId, payloadJSON: payload)
    }

    /// Findings with their latest disposition applied.
    public func findings(itemId: Int64, reviewId: Int64? = nil) -> [ReviewFinding] {
        let base = ((try? db.records(kind: "finding", itemId: itemId)) ?? []).compactMap { decode(ReviewFinding.self, $0.payloadJSON) }
        var latest: [String: (ReviewFinding.Disposition, String)] = [:]
        for r in (try? db.records(kind: "finding_disposition", itemId: itemId)) ?? [] {
            if let d = decode([String: String].self, r.payloadJSON), let disp = d["disposition"].flatMap(ReviewFinding.Disposition.init(rawValue:)) {
                latest[r.key] = (disp, d["reason"] ?? "")
            }
        }
        return base.filter { reviewId == nil || $0.reviewId == reviewId }.map { f in
            var f = f
            if let l = latest[f.id] { f.disposition = l.0; f.reason = l.1 }
            return f
        }
    }

    // MARK: Waivers (the owner accepts a check that is not green, with a reason)

    public func addWaiver(projectId: String, itemId: Int64, checkId: String, reason: String) throws {
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LabDBError.invalidTransition("Chấp nhận một cửa chưa xanh phải ghi lý do.") }
        try db.appendRecord(projectId: projectId, itemId: itemId, kind: "waiver", key: checkId, payloadJSON: try encode(["reason": trimmed]))
    }

    public func waiver(itemId: Int64, checkId: String) -> String? {
        ((try? db.records(kind: "waiver", itemId: itemId)) ?? []).last { $0.key == checkId }
            .flatMap { decode([String: String].self, $0.payloadJSON)?["reason"] }
    }
}
