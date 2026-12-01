import Foundation

/// Everything an export may say. Built from the lab's records; an export never states a number that is not in here.
public struct RoundFacts: Sendable {
    public var itemId: Int64
    public var title: String
    public var kind: ItemKind
    public var branch: String?
    public var date: Date
    public var mergeCommit: String?
    public var comparisons: [SuiteComparison]
    /// Measurements of `main` taken by the lead after the merge (phase `lead`), by suite.
    public var leadRuns: [BaseSuiteRun]
    public var ownSuites: [String]
    public var tests: EvidenceNote?
    public var ratchet: EvidenceNote?
    public var reviews: [ReviewRecord]
    public var findings: [ReviewFinding]
    public var callsSpent: Int?
    public var agentClaim: EvidenceNote?
    public var leadRemeasure: EvidenceNote?
    public var gate: GateReport?
    public var criteriaChangeCounts: [String: Int]

    public init(
        itemId: Int64, title: String, kind: ItemKind = .fix, branch: String? = nil, date: Date = Date(), mergeCommit: String? = nil,
        comparisons: [SuiteComparison] = [], leadRuns: [BaseSuiteRun] = [], ownSuites: [String] = [], tests: EvidenceNote? = nil, ratchet: EvidenceNote? = nil,
        reviews: [ReviewRecord] = [], findings: [ReviewFinding] = [], callsSpent: Int? = nil, agentClaim: EvidenceNote? = nil, leadRemeasure: EvidenceNote? = nil,
        gate: GateReport? = nil, criteriaChangeCounts: [String: Int] = [:]
    ) {
        self.itemId = itemId
        self.title = title
        self.kind = kind
        self.branch = branch
        self.date = date
        self.mergeCommit = mergeCommit
        self.comparisons = comparisons
        self.leadRuns = leadRuns
        self.ownSuites = ownSuites
        self.tests = tests
        self.ratchet = ratchet
        self.reviews = reviews
        self.findings = findings
        self.callsSpent = callsSpent
        self.agentClaim = agentClaim
        self.leadRemeasure = leadRemeasure
        self.gate = gate
        self.criteriaChangeCounts = criteriaChangeCounts
    }
}

public struct ExportBundle: Equatable, Sendable {
    public var decisionLine: String
    public var levelNotes: [String]
    public var stateMarkdown: String
    public var leadLogEntry: String
    public var commitMessage: String
    /// What the exports could not say because the evidence is not recorded. Shown above the texts.
    public var missing: [String]
}

public enum RoundExports {
    // MARK: Number formatting

    static func rate(_ passes: Int, _ trials: Int) -> String {
        trials == 0 ? "chưa đo" : "\(passes)/\(trials) (\(EvalResultParser.percent(passes, trials)))"
    }

    static func rateEN(_ passes: Int, _ trials: Int) -> String {
        trials == 0 ? "not measured" : "\(passes)/\(trials) (\(Int((Double(passes) / Double(trials) * 100).rounded()))%)"
    }

    static func runRate(_ r: BaseSuiteRun) -> (Int, Int) { GateEvaluator.suiteRate(r) }

    /// «`suite` a/b (x%) → c/d (y%)», or the missing side named.
    public static func beforeAfter(_ c: SuiteComparison, english: Bool = false) -> String {
        func side(_ r: BaseSuiteRun?, _ name: String) -> String {
            guard let r else { return english ? "\(name) not measured" : "\(name) chưa đo" }
            let (p, t) = runRate(r)
            return english ? rateEN(p, t) : rate(p, t)
        }
        return "`\(c.suite)` \(side(c.before, "trước")) → \(side(c.after, "sau"))"
    }

    static func dateVN(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "dd/MM/yyyy"
        f.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")
        return f.string(from: d)
    }

    static func dateShort(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "dd/MM"
        f.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")
        return f.string(from: d)
    }

    // MARK: What is missing

    public static func missingEvidence(_ f: RoundFacts) -> [String] {
        var m: [String] = []
        if f.comparisons.isEmpty { m.append("chưa có số đo trước/sau nào") }
        for c in f.comparisons {
            if c.before == nil { m.append("bộ `\(c.suite)`: chưa đo «trước»") }
            if c.after == nil { m.append("bộ `\(c.suite)`: chưa đo «sau»") }
        }
        if f.ownSuites.isEmpty { m.append("chưa khai bộ riêng của mục") }
        if f.tests == nil { m.append("chưa chạy test trên worktree") }
        if f.ratchet == nil { m.append("chưa đếm khóa trần regex") }
        if f.reviews.isEmpty { m.append("chưa có review độc lập") }
        if f.callsSpent == nil || f.callsSpent == 0 { m.append("chưa ghi số lần gọi model của các lượt đo") }
        if f.leadRemeasure == nil && f.leadRuns.isEmpty { m.append("lead chưa đo lại trên main (số của agent chưa được kiểm)") }
        if f.mergeCommit == nil { m.append("chưa gộp: chưa có mã commit gộp") }
        return m
    }

    // MARK: Sentences from evidence

    static func measuredSentence(_ f: RoundFacts) -> String {
        let parts = f.comparisons.filter { $0.before != nil && $0.after != nil }.map { beforeAfter($0) }
        return parts.isEmpty ? "THIẾU: chưa có cặp số đo trước/sau." : parts.joined(separator: "; ")
    }

    static func regressionSentence(_ f: RoundFacts) -> String {
        let hard = f.comparisons.filter { $0.regressedCount > 0 }
        let flaky = f.comparisons.filter { $0.flakyRegressedCount > 0 }
        var out: [String] = []
        for c in hard { out.append("tụt ở `\(c.suite)`: " + c.rows.filter { $0.delta == .regressed }.map(\.caseId).joined(separator: ", ")) }
        for c in flaky { out.append("tụt ở ca dao động của `\(c.suite)`: " + c.rows.filter { $0.delta == .flakyRegressed }.map(\.caseId).joined(separator: ", ")) }
        return out.isEmpty ? "không ca nào tụt" : out.joined(separator: "; ")
    }

    static func reviewSentence(_ f: RoundFacts) -> String {
        guard let l = f.reviews.last else { return "THIẾU: chưa review độc lập." }
        let fixed = f.findings.filter { $0.disposition == .fixed }.count
        let rejected = f.findings.filter { $0.disposition == .rejected }.count
        let open = f.findings.filter { $0.disposition == .open }.count
        return "review độc lập \(l.provider)/\(l.model) \(f.reviews.count) lượt (cuối ở \(l.commit), phán quyết \(l.verdict)): \(f.findings.count) phát hiện, \(fixed) sửa, \(rejected) bác kèm lý do, \(open) chưa xử lý"
    }

    static func claimVersusLead(_ f: RoundFacts) -> String {
        var parts: [String] = []
        parts.append(f.agentClaim.map { "agent nói: \($0.summary)" } ?? "agent: chưa ghi lời khai")
        if !f.leadRuns.isEmpty {
            parts.append("lead đo lại trên main: " + f.leadRuns.map { r -> String in let (p, t) = runRate(r); return "`\(r.suite)` \(rate(p, t)) ở \(r.commit)" }.joined(separator: "; "))
        } else if let l = f.leadRemeasure {
            parts.append("lead đo lại trên main: \(l.summary)")
        } else {
            parts.append("lead đo lại trên main: THIẾU")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Texts

    public static func nextDecisionCode(existing: [DecisionEntry]) -> String {
        let nums = existing.compactMap { e -> Int? in e.code.hasPrefix("Q") ? Int(e.code.dropFirst()) : nil }
        return "Q\((nums.max() ?? 0) + 1)"
    }

    /// One table row for `decisions.md` (append-only). Only a merged item has one: a decision is what the owner approved.
    public static func decisionLine(_ f: RoundFacts, code: String) -> String {
        guard f.mergeCommit != nil else { return "(Chưa gộp: chưa có dòng quyết định. Lab chỉ xuất dòng này sau khi sếp bấm Merge.)" }
        let what = "Gộp `\(f.branch ?? "nhánh của mục #\(f.itemId)")` vào `main` (\(f.mergeCommit ?? "")): \(f.title). Đo bằng model thật: \(measuredSentence(f)); \(regressionSentence(f)). \(f.tests.map { "Test: \($0.summary)." } ?? "THIẾU: test chưa chạy.") \(f.ratchet.map { "Khóa trần regex: \($0.summary)." } ?? "THIẾU: chưa đếm khóa trần regex.")"
        return "| \(code) | \(dateShort(f.date)) | \(what) |"
    }

    /// Proposed «Hiện có» sentence for the gates of `levels.md` that the item's suites feed. The score column is NOT touched:
    /// the lab never grades a level (the lead does, after reading the numbers).
    public static func levelNotes(_ f: RoundFacts, gates: [GateInfo], suiteToGate: [String: String]) -> [String] {
        var notes: [String] = []
        for c in f.comparisons {
            guard let a = c.after, let gateName = suiteToGate[c.suite], let gate = gates.first(where: { $0.name.contains(gateName) || gateName.contains($0.name) }) else {
                if f.comparisons.contains(where: { $0.suite == c.suite }) && suiteToGate[c.suite] == nil {
                    notes.append("Bộ `\(c.suite)` không gắn với cửa nào trong levels.md: không đề xuất sửa hàng nào cho bộ này.")
                }
                continue
            }
            let (p, t) = runRate(a)
            var sentence = "\(dateShort(f.date)) \(c.suite): \(beforeAfter(c))"
            if let line = a.detail?.summaryLines.first(where: { $0.contains("từ chối oan") }) { sentence += " (\(line))" }
            sentence += f.mergeCommit.map { ", gộp \($0)" } ?? ", chưa gộp"
            if !f.leadRuns.contains(where: { $0.suite == c.suite }) { sentence += " [số của agent/lab, lead chưa đo lại trên main]" }
            _ = (p, t)
            notes.append("Cửa «\(gate.name)» (ngưỡng: \(gate.threshold); điểm hiện \(gate.score)/\(gate.maxScore), giữ nguyên, lead tự chấm): thêm vào cột «Hiện có»: \(sentence).")
        }
        return notes
    }

    /// A proposal for the new `state.md`: the current text with the date line refreshed and one evidence line added under «Đang ở đâu».
    /// Nothing else changes; the owner or lead rewrites the rest (state.md is overwritten by whoever ends the session).
    public static func stateMarkdown(current: String, _ f: RoundFacts) -> String {
        var lines = current.components(separatedBy: "\n")
        let fresh = "Cập nhật: \(dateVN(f.date)) (đề xuất của lab sau mục #\(f.itemId); lead đọc lại và ghi đè)."
        if let i = lines.firstIndex(where: { $0.hasPrefix("Cập nhật:") }) { lines[i] = fresh }
        let bullet = "- Vòng «\(f.title)» (#\(f.itemId)): \(measuredSentence(f)); \(regressionSentence(f)); \(f.mergeCommit.map { "gộp \($0)" } ?? "chưa gộp"). \(claimVersusLead(f))."
        if let h = lines.firstIndex(where: { $0.hasPrefix("## Đang ở đâu") }) {
            lines.insert(bullet, at: min(h + 2, lines.count))
        } else {
            lines.append(bullet)
        }
        return lines.joined(separator: "\n")
    }

    public static func stateLineWarning(_ text: String) -> String? {
        let n = text.components(separatedBy: "\n").count
        return n >= 80 ? "state.md có \(n) dòng, phải dưới 80: lead cần rút gọn khi ghi đè." : nil
    }

    public static func leadLogEntry(_ f: RoundFacts) -> String {
        var b: [String] = []
        b.append("- Mục #\(f.itemId) (\(f.kind.label)): \(f.title). \(f.mergeCommit.map { "Gộp \($0)" } ?? "Chưa gộp").")
        b.append("- Số đo model thật: \(measuredSentence(f)). Hồi quy: \(regressionSentence(f)).")
        let flaky = f.comparisons.flatMap { c in c.rows.filter { $0.flakyNote != nil }.map { "`\($0.caseId)` (\($0.flakyNote ?? ""))" } }
        if !flaky.isEmpty { b.append("- Ca dao động, không tính là tụt hay tốt hơn khi chưa đo lại: \(flaky.joined(separator: ", ")).") }
        let lines = f.comparisons.compactMap { $0.after?.detail?.summaryLines }.flatMap { $0 }
        if !lines.isEmpty { b.append("- Chỉ số riêng của bộ: \(lines.joined(separator: " | ")).") }
        b.append("- Test: \(f.tests.map(\.summary) ?? "THIẾU: chưa chạy trên worktree"). Khóa trần regex: \(f.ratchet.map(\.summary) ?? "THIẾU: chưa đếm").")
        b.append("- \(reviewSentence(f)).")
        b.append("- \(claimVersusLead(f)).")
        let cc = f.criteriaChangeCounts.filter { $0.value > 0 }.sorted { $0.key < $1.key }.map { "`\($0.key)` \($0.value) mục" }
        if !cc.isEmpty { b.append("- Tiêu chí bộ đo đã đổi (`criteria_changes`): \(cc.joined(separator: ", ")).") }
        b.append("- Số lần gọi model của các lượt đo: \(f.callsSpent.map(String.init) ?? "THIẾU: chưa ghi").")
        return "## \(dateVN(f.date)) — \(f.title)\n\n" + b.joined(separator: "\n")
    }

    /// Merge commit message in the repo's own style («Real model, …: pass a% -> b%. Keyword-regex ratchet x -> y.»).
    public static func commitMessage(_ f: RoundFacts) -> String {
        let subject = "Merge \(f.title)"
        var body: [String] = []
        let parts = f.comparisons.filter { $0.before != nil && $0.after != nil }.map { c -> String in
            let b = runRate(c.before!), a = runRate(c.after!)
            return "\(c.suite) \(rateEN(b.0, b.1)) -> \(rateEN(a.0, a.1))"
        }
        body.append(parts.isEmpty ? "Real model: no before/after measurement recorded." : "Real model: " + parts.joined(separator: "; ") + ".")
        let reg = f.comparisons.filter { $0.regressedCount > 0 || $0.flakyRegressedCount > 0 }
        body.append(reg.isEmpty ? "No task got worse on the measured suites." : "Tasks that got worse: " + reg.flatMap { c in c.rows.filter { $0.delta == .regressed || $0.delta == .flakyRegressed }.map { "\($0.caseId)\($0.delta == .flakyRegressed ? " (flaky)" : "")" } }.joined(separator: ", ") + ".")
        if let r = f.ratchet { body.append("Keyword-regex ratchet: \(r.summary).") }
        if let t = f.tests { body.append("Tests: \(t.summary).") }
        return subject + "\n\n" + body.joined(separator: "\n")
    }

    public static func bundle(_ f: RoundFacts, existingDecisions: [DecisionEntry], currentState: String, gates: [GateInfo], suiteToGate: [String: String]) -> ExportBundle {
        ExportBundle(
            decisionLine: decisionLine(f, code: nextDecisionCode(existing: existingDecisions)),
            levelNotes: levelNotes(f, gates: gates, suiteToGate: suiteToGate),
            stateMarkdown: stateMarkdown(current: currentState, f),
            leadLogEntry: leadLogEntry(f),
            commitMessage: commitMessage(f),
            missing: missingEvidence(f)
        )
    }
}
