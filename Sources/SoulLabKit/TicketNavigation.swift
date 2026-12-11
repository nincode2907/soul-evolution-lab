import Foundation

/// Tabs of a ticket (owner 02/12/2026): the decision box stays on top, the rest is split so nothing needs a long scroll.
public enum TicketTab: String, CaseIterable, Identifiable, Sendable {
    case overview, codeReview, diff, measure, history

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .overview: return "Tổng quan"
        case .codeReview: return "Code & Review"
        case .diff: return "Diff"
        case .measure: return "Đo & Cửa"
        case .history: return "Lịch sử"
        }
    }

    public var icon: String {
        switch self {
        case .overview: return "doc.text"
        case .codeReview: return "arrow.triangle.2.circlepath"
        case .diff: return "plusminus"
        case .measure: return "gauge.with.dots.needle.33percent"
        case .history: return "clock"
        }
    }

    /// The tab that fits the step the ticket is at.
    public static func natural(for item: ImprovementItem) -> TicketTab {
        switch item.state {
        case .working, .measuring, .resultReady, .failed where item.worktreePath != nil: return .codeReview
        default: return .overview
        }
    }

    /// Fallback guess of the tab a message is about («Review độc lập #6 xong» → Code & Review), for messages that do not
    /// carry their tab. Phrases about the plan or a new ticket are checked first: «Đã duyệt kế hoạch v1 … lệnh code» is
    /// about the plan (the code has not started), «Đã tạo ticket … lập kế hoạch và đo» is about a new ticket.
    public static func forMessage(_ text: String) -> TicketTab? {
        let t = text.lowercased()
        let planFirst = ["duyệt kế hoạch v", "thẻ kế hoạch", "đã tạo", "đã tách", "ticket nháp"]
        if planFirst.contains(where: { t.contains($0) }) { return .overview }
        if t.contains("review") || t.contains("code") || t.contains("thực thi") || t.contains("kiểm lại") || t.contains("vòng") { return .codeReview }
        if t.contains("đo") || t.contains("test lại") || t.contains("kỳ vọng") || t.contains("merge") { return .measure }
        if t.contains("kế hoạch") || t.contains("tách") || t.contains("gộp") || t.contains("tạo") { return .overview }
        return nil
    }
}

/// The steps of the ticket list in «Lab cải tiến» (besides «Tất cả»): a ticket is listed under exactly one.
public enum TicketStep: Sendable, Equatable {
    case plan, code, review

    /// The step whose list holds a ticket in this state; nil when only «Tất cả» shows it (a stopped ticket).
    public static func of(_ state: ItemState) -> TicketStep? {
        switch state {
        case .draft, .planning, .planReady, .failed: return .plan
        case .planApproved, .working, .measuring, .pausedLimit: return .code
        case .resultReady, .merged, .discarded: return .review
        case .cancelled: return nil
        }
    }
}

/// Where a «Xem» / «Mở ticket» button leads: the ticket, its project when another one is selected, and the tab.
public struct TicketRoute: Equatable, Sendable {
    public let itemId: Int64
    /// Set when the ticket belongs to another project than the selected one: that project must be selected first,
    /// otherwise the improvement screen (which lists the selected project only) falls back to its first ticket.
    public let switchProject: String?
    /// nil = the tab that fits the ticket's step.
    public let tab: TicketTab?

    public init(itemId: Int64, switchProject: String?, tab: TicketTab?) {
        self.itemId = itemId
        self.switchProject = switchProject
        self.tab = tab
    }
}

public enum TicketNavigation {
    /// The one way every button opens a ticket. An unknown ticket (deleted, or not loaded yet) stays in the selected project.
    public static func route(to itemId: Int64, tab: TicketTab? = nil, items: [ImprovementItem], selectedProjectId: String) -> TicketRoute {
        let project = items.first { $0.id == itemId }?.projectId
        return TicketRoute(itemId: itemId, switchProject: project == selectedProjectId ? nil : project, tab: tab)
    }

    /// The tab «Xem» on a message opens: the tab the message was sent with, else a guess from its words, else the
    /// ticket's own step (nil).
    public static func bannerTab(explicit: TicketTab?, message: String?) -> TicketTab? {
        explicit ?? message.flatMap(TicketTab.forMessage)
    }
}
