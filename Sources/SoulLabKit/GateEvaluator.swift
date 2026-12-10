import Foundation

public enum GateStatus: String, Codable, Sendable {
    case pass
    case fail
    /// The evidence is missing or outdated: nothing is wrong yet, but nothing is proven either.
    case pending
    /// Evidence exists and is ambiguous (a drop on a flaky task): the owner decides, with a written reason, or measures again.
    case needsDecision
    /// An optional guard the owner has not switched on.
    case off
    /// The owner accepted a pending / ambiguous check, with a reason.
    case waived
}

public struct GateCheck: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public var status: GateStatus
    public var detail: String
    /// False for checks that can only be done after the merge (the lead's re-measurement on `main`).
    public let blocksMerge: Bool
    public let isGuard: Bool
    public var waiverReason: String?

    /// Only pending and ambiguous checks can be waived; a failed check cannot.
    public var isWaivable: Bool { status == .pending || status == .needsDecision }
    public var isBlocking: Bool { blocksMerge && status != .pass && status != .off && status != .waived }

    public init(id: String, title: String, status: GateStatus, detail: String, blocksMerge: Bool = true, isGuard: Bool = false, waiverReason: String? = nil) {
        self.id = id
        self.title = title
        self.status = status
        self.detail = detail
        self.blocksMerge = blocksMerge
        self.isGuard = isGuard
        self.waiverReason = waiverReason
    }
}

public struct GateReport: Equatable, Sendable {
    public let checks: [GateCheck]
    public var canMerge: Bool { !checks.contains { $0.isBlocking } }
    /// One line per blocking check, for the Merge lock and the engine's refusal.
    public var blockers: [String] { checks.filter { $0.isBlocking }.map { "\($0.title): \($0.detail)" } }
    public var postMerge: [GateCheck] { checks.filter { !$0.blocksMerge } }
}

/// Everything the gates read. Built by the engine from the lab's records, git and the project's files; the evaluator itself touches nothing.
public struct GateContext: Sendable {
    public var item: ImprovementItem
    public var config: RoundConfig
    public var card: ResultCard?
    public var comparisons: [SuiteComparison]
    public var ownSuites: [String]
    public var worktreeHead: String?
    public var tests: EvidenceNote?
    public var knownFailures: KnownFailureList
    public var ratchet: EvidenceNote?
    public var reviews: [ReviewRecord]
    public var findings: [ReviewFinding]
    public var leadRemeasure: EvidenceNote?
    public var agentClaim: EvidenceNote?
    public var promptSize: EvidenceNote?
    public var criteriaAck: EvidenceNote?
    public var diffTouchesEval: Bool
    public var waivers: [String: String]
    public var heldOutMeasured: [String]
    /// Ticket made from a review round with expectations: its latest judged re-test.
    public var expectation: ExpectationGateInput?

    public init(
        item: ImprovementItem, config: RoundConfig, card: ResultCard? = nil, comparisons: [SuiteComparison] = [], ownSuites: [String] = [],
        worktreeHead: String? = nil, tests: EvidenceNote? = nil, knownFailures: KnownFailureList = KnownFailureList(), ratchet: EvidenceNote? = nil,
        reviews: [ReviewRecord] = [], findings: [ReviewFinding] = [], leadRemeasure: EvidenceNote? = nil, agentClaim: EvidenceNote? = nil,
        promptSize: EvidenceNote? = nil, criteriaAck: EvidenceNote? = nil, diffTouchesEval: Bool = false, waivers: [String: String] = [:], heldOutMeasured: [String] = [],
        expectation: ExpectationGateInput? = nil
    ) {
        self.item = item
        self.config = config
        self.card = card
        self.comparisons = comparisons
        self.ownSuites = ownSuites
        self.worktreeHead = worktreeHead
        self.tests = tests
        self.knownFailures = knownFailures
        self.ratchet = ratchet
        self.reviews = reviews
        self.findings = findings
        self.leadRemeasure = leadRemeasure
        self.agentClaim = agentClaim
        self.promptSize = promptSize
        self.criteriaAck = criteriaAck
        self.diffTouchesEval = diffTouchesEval
        self.waivers = waivers
        self.heldOutMeasured = heldOutMeasured
        self.expectation = expectation
    }
}

public struct ExpectationGateInput: Equatable, Sendable {
    public let total: Int
    public let passed: Int
    public let judged: Int
    /// Commit of the «after» run; nil when there is none.
    public let commit: String?
    public let worktreeHead: String?
    /// Issues of the ticket not met yet, one line each («V2 Trích ký ức: 1/3 tin đạt»).
    public let unmetIssues: [String]

    public init(total: Int, passed: Int, judged: Int, commit: String?, worktreeHead: String?, unmetIssues: [String] = []) {
        self.total = total; self.passed = passed; self.judged = judged; self.commit = commit; self.worktreeHead = worktreeHead
        self.unmetIssues = unmetIssues
    }
}

public enum GateEvaluator {
    public static func evaluate(_ c: GateContext) -> GateReport {
        var checks: [GateCheck] = [
            verify(c), freshness(c), ownSuite(c), regression(c), tests(c), ratchet(c), review(c), expectations(c),
        ]
        checks.append(contentsOf: guards(c))
        checks.append(leadRemeasure(c))
        checks = checks.map { check in
            guard !check.isGuard, !c.config.requiredGates.contains(check.id) else { return check }
            return GateCheck(id: check.id, title: check.title, status: .off, detail: "không áp dụng cho dự án này", blocksMerge: false)
        }
        // Waivers turn pending / ambiguous checks into «waived» (never a failed one).
        checks = checks.map { check in
            guard check.isWaivable, let reason = c.waivers[check.id] else { return check }
            var w = check
            w.status = .waived
            w.waiverReason = reason
            return w
        }
        return GateReport(checks: checks)
    }

    /// Owner 02/12/2026: a ticket made from real chats is merged only when its messages, sent again, meet the expectations
    /// (or the owner waives it with a reason). Tickets without expectations are not concerned.
    static func expectations(_ c: GateContext) -> GateCheck {
        let title = "Kỳ vọng trên tin nhắn thật"
        guard let e = c.expectation, e.total > 0 else { return GateCheck(id: "expect", title: title, status: .off, detail: "ticket không có kỳ vọng") }
        guard let commit = e.commit else { return GateCheck(id: "expect", title: title, status: .pending, detail: "Chưa test lại kỳ vọng trên worktree (\(e.total) tin nhắn).") }
        if let head = e.worktreeHead, !sameCommit(commit, head) {
            return GateCheck(id: "expect", title: title, status: .pending, detail: "Lần test ở \(commit), worktree nay ở \(head): test lại.")
        }
        if e.judged < e.total {
            return GateCheck(id: "expect", title: title, status: .pending, detail: "Người chấm mới chấm \(e.judged)/\(e.total) tin nhắn.")
        }
        if e.passed == e.total { return GateCheck(id: "expect", title: title, status: .pass, detail: "\(e.passed)/\(e.total) tin nhắn đạt mọi kỳ vọng.") }
        let which = e.unmetIssues.isEmpty ? "" : " Chưa đạt: " + e.unmetIssues.joined(separator: "; ") + "."
        return GateCheck(id: "expect", title: title, status: .needsDecision,
                         detail: "\(e.passed)/\(e.total) tin nhắn đạt mọi kỳ vọng.\(which) Sửa tiếp, tách vấn đề chưa đạt ra ticket sau, hoặc bỏ qua kèm lý do.")
    }

    public static func sameCommit(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b, !a.isEmpty, !b.isEmpty, a != "-", b != "-" else { return false }
        return a.hasPrefix(b) || b.hasPrefix(a)
    }

    // MARK: Checks

    /// Written in the result card when the project has no verify command (Lingora, 09/12/2026: three milestones merged with Rust
    /// that never compiled, because «the lab will run it» and the lab had nothing to run).
    public static let noVerifyCommandsLine = "lệnh kiểm: project chưa có lệnh nào"

    static func verify(_ c: GateContext) -> GateCheck {
        guard let card = c.card else { return GateCheck(id: "verify", title: "Lệnh kiểm và đường dẫn cấm", status: .pending, detail: "Chưa có thẻ kết quả.") }
        if card.verdict == "offer", card.verifySummary.contains(noVerifyCommandsLine) {
            return GateCheck(id: "verify", title: "Lệnh kiểm và đường dẫn cấm", status: .pending,
                             detail: "Project chưa có lệnh kiểm: không có gì chứng minh bản vá build được và qua test. Thêm lệnh kiểm ở Cài đặt project rồi «Kiểm lại kết quả», hoặc chấp nhận kèm lý do.")
        }
        if card.verdict == "offer" { return GateCheck(id: "verify", title: "Lệnh kiểm và đường dẫn cấm", status: .pass, detail: card.verifySummary.replacingOccurrences(of: "\n", with: "; ")) }
        return GateCheck(id: "verify", title: "Lệnh kiểm và đường dẫn cấm", status: .fail, detail: card.reasons.isEmpty ? "verdict \(card.verdict)" : card.reasons)
    }

    /// Every «after» run must be of the worktree's current commit and every «before» run of the commit the item branched from.
    static func freshness(_ c: GateContext) -> GateCheck {
        let title = "Số đo còn mới"
        var problems: [String] = []
        for cmp in c.comparisons {
            if let a = cmp.after, let head = c.worktreeHead, !sameCommit(a.commit, head) {
                problems.append("`\(cmp.suite)` đo “sau” ở \(a.commit), worktree nay ở \(head)")
            }
            if let b = cmp.before, let base = c.item.baseCommit, !sameCommit(b.commit, base) {
                problems.append("`\(cmp.suite)` đo “trước” ở \(b.commit), mục rẽ nhánh từ \(base)")
            }
        }
        if c.comparisons.isEmpty { return GateCheck(id: "fresh", title: title, status: .pending, detail: "Chưa đo bộ nào.") }
        return problems.isEmpty
            ? GateCheck(id: "fresh", title: title, status: .pass, detail: "Mọi số đo cùng mã với worktree.")
            : GateCheck(id: "fresh", title: title, status: .fail, detail: problems.joined(separator: "; ") + ". Đo lại.")
    }

    static func suiteRate(_ run: BaseSuiteRun) -> (passes: Int, trials: Int) {
        if let d = run.detail, d.totalTrials > 0 { return (d.totalTrialPasses, d.totalTrials) }
        return (run.score, run.total)
    }

    static func ownSuite(_ c: GateContext) -> GateCheck {
        let title = "Bộ riêng của mục tốt hơn"
        let own = c.ownSuites.isEmpty ? c.comparisons.map(\.suite).filter { !c.config.regressionSuites.contains($0) } : c.ownSuites
        if own.isEmpty {
            return GateCheck(id: "own_suite", title: title, status: .pending, detail: "Chưa khai bộ riêng của mục (kế hoạch) và chưa đo bộ nào ngoài bộ hồi quy.")
        }
        var lines: [String] = []
        var worst: GateStatus = .pass
        for name in own {
            guard let cmp = c.comparisons.first(where: { $0.suite == name }), let b = cmp.before, let a = cmp.after else {
                lines.append("`\(name)` chưa đo đủ trước và sau")
                worst = .pending
                continue
            }
            let br = suiteRate(b), ar = suiteRate(a)
            let line = "`\(name)` \(br.passes)/\(br.trials) → \(ar.passes)/\(ar.trials)"
            if cmp.unmeasuredCount > 0 {
                lines.append("\(line), còn \(cmp.unmeasuredCount) ca chưa đo được")
                if worst == .pass { worst = .pending }
                continue
            }
            let better = br.trials > 0 && ar.trials > 0 && Double(ar.passes) / Double(ar.trials) > Double(br.passes) / Double(br.trials)
            if better {
                lines.append(line + (cmp.flakyRegressedCount > 0 ? " (có \(cmp.flakyRegressedCount) ca dao động tụt)" : ""))
            } else {
                lines.append("\(line): không tốt hơn (N6)")
                worst = .fail
            }
        }
        return GateCheck(id: "own_suite", title: title, status: worst, detail: lines.joined(separator: "; "))
    }

    static func regression(_ c: GateContext) -> GateCheck {
        let title = "Bộ hồi quy không tụt"
        var lines: [String] = []
        var status: GateStatus = .pass
        func raise(_ s: GateStatus) {
            let rank: [GateStatus: Int] = [.pass: 0, .needsDecision: 1, .pending: 2, .fail: 3]
            if (rank[s] ?? 0) > (rank[status] ?? 0) { status = s }
        }
        if c.config.regressionSuites.isEmpty {
            return GateCheck(id: "regression", title: title, status: .pass, detail: "Dự án chưa khai bộ hồi quy.")
        }
        for name in c.config.regressionSuites {
            guard let cmp = c.comparisons.first(where: { $0.suite == name }), cmp.before != nil, cmp.after != nil else {
                lines.append("`\(name)` chưa đo đủ trước và sau")
                raise(.pending)
                continue
            }
            if cmp.regressedCount > 0 {
                let ids = cmp.rows.filter { $0.delta == .regressed }.map(\.caseId).joined(separator: ", ")
                lines.append("`\(name)` tụt \(cmp.regressedCount) ca: \(ids)")
                raise(.fail)
            }
            if cmp.flakyRegressedCount > 0 {
                let ids = cmp.rows.filter { $0.delta == .flakyRegressed }.map(\.caseId).joined(separator: ", ")
                lines.append("`\(name)` tụt ở ca hay dao động: \(ids). Đo lại ba lần hoặc sếp ghi lý do chấp nhận")
                raise(.needsDecision)
            }
            if cmp.unmeasuredCount > 0 {
                lines.append("`\(name)` còn \(cmp.unmeasuredCount) ca chưa đo được")
                raise(.pending)
            }
            if cmp.regressedCount == 0 && cmp.flakyRegressedCount == 0 && cmp.unmeasuredCount == 0 {
                let a = suiteRate(cmp.after!), b = suiteRate(cmp.before!)
                lines.append("`\(name)` \(b.passes)/\(b.trials) → \(a.passes)/\(a.trials)")
            }
        }
        return GateCheck(id: "regression", title: title, status: status, detail: lines.joined(separator: "; "))
    }

    static func tests(_ c: GateContext) -> GateCheck {
        let title = "Test chỉ trượt lỗi đã biết"
        guard let t = c.tests else {
            return GateCheck(id: "tests", title: title, status: .pending, detail: "Chưa chạy bộ test trên worktree.")
        }
        guard sameCommit(t.commit, c.worktreeHead) else {
            return GateCheck(id: "tests", title: title, status: .pending, detail: "Test chạy ở \(t.commit), worktree nay ở \(c.worktreeHead ?? "-"): chạy lại.")
        }
        let line = t.summary
        if t.status == .ok { return GateCheck(id: "tests", title: title, status: .pass, detail: line) }
        return GateCheck(id: "tests", title: title, status: .fail, detail: ([line] + t.details.prefix(6)).joined(separator: "; "))
    }

    static func ratchet(_ c: GateContext) -> GateCheck {
        let title = "Khóa trần regex không tăng"
        guard let r = c.ratchet else { return GateCheck(id: "ratchet", title: title, status: .pending, detail: "Chưa đếm trên worktree.") }
        guard sameCommit(r.commit, c.worktreeHead) else { return GateCheck(id: "ratchet", title: title, status: .pending, detail: "Đếm ở \(r.commit), worktree nay ở \(c.worktreeHead ?? "-"): đếm lại.") }
        return GateCheck(id: "ratchet", title: title, status: r.status == .ok ? .pass : .fail, detail: ([r.summary] + r.details.prefix(6)).joined(separator: "; "))
    }

    static func review(_ c: GateContext) -> GateCheck {
        let title = "Review độc lập xong, mọi phát hiện đã xử lý"
        let st = ReviewStatus.compute(reviews: c.reviews, findings: c.findings, headCommit: c.worktreeHead)
        if st.latest == nil { return GateCheck(id: "review", title: title, status: .pending, detail: "Chưa có review độc lập.") }
        if st.blockers.isEmpty {
            let l = st.latest!
            return GateCheck(id: "review", title: title, status: .pass, detail: "\(l.provider)/\(l.model) ở \(l.commit), phán quyết \(l.verdict), \(st.findings.count) phát hiện đã xử lý, \(st.passes) lượt review.")
        }
        // A review of old code or open findings is not «wrong», it is not finished.
        let hard = st.latest?.verdict == "reject"
        return GateCheck(id: "review", title: title, status: hard ? .fail : .pending, detail: st.blockers.joined(separator: " "))
    }

    static func leadRemeasure(_ c: GateContext) -> GateCheck {
        let title = "Lead đo lại trên main sau khi gộp"
        var parts: [String] = []
        if let a = c.agentClaim { parts.append("lời agent: \(a.summary)") }
        guard let l = c.leadRemeasure else {
            return GateCheck(id: "lead_remeasure", title: title, status: .pending, detail: (parts + ["chưa có số đo của lead trên main"]).joined(separator: "; "), blocksMerge: false)
        }
        parts.append("lead đo: \(l.summary)")
        return GateCheck(id: "lead_remeasure", title: title, status: l.status == .fail ? .fail : .pass, detail: parts.joined(separator: "; "), blocksMerge: false)
    }

    static func guards(_ c: GateContext) -> [GateCheck] {
        var out: [GateCheck] = []

        let psTitle = "Khóa trần kích thước prompt từng phần"
        if !c.config.guards.contains(RoundConfig.guardPromptSize) {
            out.append(GateCheck(id: "guard_prompt_size", title: psTitle, status: .off, detail: "Chưa bật (sếp chưa quyết).", blocksMerge: true, isGuard: true))
        } else if let p = c.promptSize {
            out.append(GateCheck(id: "guard_prompt_size", title: psTitle, status: p.status == .ok ? .pass : .fail, detail: ([p.summary] + p.details.prefix(5)).joined(separator: "; "), isGuard: true))
        } else {
            out.append(GateCheck(id: "guard_prompt_size", title: psTitle, status: .pending, detail: "Chưa có số đo kích thước prompt (dán `{phần: số ký tự}` của main và của worktree).", isGuard: true))
        }

        let hoTitle = "Bộ giữ kín (agent sửa không đọc được)"
        if !c.config.guards.contains(RoundConfig.guardHeldOut) {
            out.append(GateCheck(id: "guard_held_out", title: hoTitle, status: .off, detail: "Chưa bật (sếp chưa quyết).", blocksMerge: true, isGuard: true))
        } else if c.config.heldOutSuites.isEmpty {
            out.append(GateCheck(id: "guard_held_out", title: hoTitle, status: .pending, detail: "Chưa khai bộ giữ kín nào.", isGuard: true))
        } else {
            let missing = c.config.heldOutSuites.filter { !c.heldOutMeasured.contains($0) }
            out.append(GateCheck(id: "guard_held_out", title: hoTitle, status: missing.isEmpty ? .pass : .pending, detail: missing.isEmpty ? "Đã đo \(c.heldOutMeasured.joined(separator: ", ")) trước và sau." : "Chưa đo bộ giữ kín: \(missing.joined(separator: ", "))", isGuard: true))
        }

        let cpTitle = "Tiêu chí bộ đo do bên không viết bản vá đổi"
        if !c.config.guards.contains(RoundConfig.guardCriteriaParty) {
            out.append(GateCheck(id: "guard_criteria_party", title: cpTitle, status: .off, detail: "Chưa bật (sếp chưa quyết).", blocksMerge: true, isGuard: true))
        } else if !c.diffTouchesEval {
            out.append(GateCheck(id: "guard_criteria_party", title: cpTitle, status: .pass, detail: "Bản vá không chạm eval/ hay scripts/eval.", isGuard: true))
        } else if let ack = c.criteriaAck, ack.status == .ok {
            out.append(GateCheck(id: "guard_criteria_party", title: cpTitle, status: .pass, detail: "Đã duyệt bởi \(ack.by): \(ack.summary)", isGuard: true))
        } else {
            out.append(GateCheck(id: "guard_criteria_party", title: cpTitle, status: .pending, detail: "Bản vá đổi eval/ hay scripts/eval: cần một bên khác người viết bản vá xác nhận tiêu chí mới.", isGuard: true))
        }
        return out
    }
}
