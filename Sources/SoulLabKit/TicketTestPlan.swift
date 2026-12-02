import Foundation

/// What a ticket is tested with on Soul's real model, approved ONCE by the owner for the ticket (owner 02/12/2026): every code
/// round then runs it by itself (after PHPUnit, before the review). Changing a suite or a model needs a new approval.
public struct TicketTestPlan: Codable, Equatable, Sendable {
    /// Suites of `eval/` run without a judge (their own checks).
    public var suites: [String]
    /// Also send the ticket's real messages again and have them judged against the expectations.
    public var expectations: Bool
    /// The model Soul answers with.
    public var soulModel: String
    /// The judge of the expectations (never Soul's own model).
    public var judgeModel: String
    public var approvedAt: String

    public init(suites: [String], expectations: Bool, soulModel: String, judgeModel: String, approvedAt: String = ISO8601DateFormatter().string(from: Date())) {
        self.suites = suites; self.expectations = expectations; self.soulModel = soulModel; self.judgeModel = judgeModel; self.approvedAt = approvedAt
    }

    public var isEmpty: Bool { suites.isEmpty && !expectations }

    /// «base-suite-v1 · kỳ vọng · Soul gpt-6-luna · chấm claude-sonnet-5-5».
    public var line: String {
        var parts = suites
        if expectations { parts.append("kỳ vọng trên tin nhắn thật") }
        parts.append("Soul \(soulModel)")
        if expectations { parts.append("chấm \(judgeModel)") }
        return parts.joined(separator: " · ")
    }
}

public enum TicketTestPlans {
    public static let recordKind = "ticket_test_plan"

    public static func save(db: LabDatabase, projectId: String, itemId: Int64, _ plan: TicketTestPlan?) throws {
        let json = try plan.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) } ?? "{}"
        _ = try db.appendRecord(projectId: projectId, itemId: itemId, kind: recordKind, payloadJSON: json)
    }

    /// The approved plan; a later empty record means the owner withdrew it («Đổi»).
    public static func current(db: LabDatabase, itemId: Int64) -> TicketTestPlan? {
        guard let r = (try? db.records(kind: recordKind, itemId: itemId))?.last else { return nil }
        return try? JSONDecoder().decode(TicketTestPlan.self, from: Data(r.payloadJSON.utf8))
    }
}
