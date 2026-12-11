import Foundation
import Testing
@testable import SoulLabKit

@Suite("#44: «Xem», «Mở ticket», «Duyệt kế hoạch» lead to the right ticket, project and tab")
struct TicketNavigationTests {
    static func item(_ id: Int64, project: String, state: ItemState = .planReady, worktree: String? = nil) -> ImprovementItem {
        ImprovementItem(id: id, projectId: project, slug: "t\(id)", title: "Ticket \(id)", summary: "", kind: .fix, state: state,
                        worktreePath: worktree, createdAt: "2026-12-10T00:00:00Z", updatedAt: "2026-12-10T00:00:00Z")
    }

    static let items = [item(1, project: "a"), item(2, project: "b"), item(3, project: "a", state: .planApproved)]

    @Test("A ticket of another project switches to that project (H1, H5)")
    func otherProjectSwitches() {
        let r = TicketNavigation.route(to: 2, items: Self.items, selectedProjectId: "a")
        #expect(r == TicketRoute(itemId: 2, switchProject: "b", tab: nil))
    }

    @Test("A ticket of the selected project stays there, and keeps the tab asked for")
    func sameProjectStays() {
        let r = TicketNavigation.route(to: 3, tab: .overview, items: Self.items, selectedProjectId: "a")
        #expect(r == TicketRoute(itemId: 3, switchProject: nil, tab: .overview))
    }

    @Test("An unknown ticket does not switch the project")
    func unknownTicketStays() {
        #expect(TicketNavigation.route(to: 99, items: Self.items, selectedProjectId: "a").switchProject == nil)
    }

    @Test("The tab a message was sent with wins over the guess from its words (H3, H4)")
    func explicitTabWins() {
        // The words alone lead to «Code & Review»; the tab sent with the message must win over that guess.
        let msg = "Code xong vòng 1 của #44 (có thay đổi, review tự chạy)."
        #expect(TicketNavigation.bannerTab(explicit: nil, message: msg) == .codeReview)
        #expect(TicketNavigation.bannerTab(explicit: .measure, message: msg) == .measure)
        #expect(TicketNavigation.bannerTab(explicit: nil, message: nil) == nil)
    }

    @Test("Messages without a tab: the guess fits what the message is about (H3)", arguments: [
        ("Đã duyệt kế hoạch v1 cho Đợt 3 #44.", TicketTab.overview),
        ("Đã duyệt kế hoạch v1 cho Đợt 3 #44. Lời sếp dặn sẽ đi cùng lệnh code.", .overview),
        ("Thẻ kế hoạch v2 cho Đợt 3 #44 đã sẵn sàng chờ duyệt.", .overview),
        ("Đã tạo ticket #45 gồm 3 vấn đề: một worktree, một lần lập kế hoạch và đo.", .overview),
        ("Đã tách V2 sang ticket nháp #46. Cổng “Kỳ vọng” của #44 không tính vấn đề này nữa.", .overview),
        ("Đã gộp 2 ticket nháp (#7, #8) thành #47 gồm 3 vấn đề.", .overview),
        ("Code xong vòng 1 của #44 (có thay đổi, review tự chạy).", .codeReview),
        ("Review độc lập #6 xong (phán quyết: accept).", .codeReview),
        ("Đã kiểm lại #44: có thay đổi, chờ review.", .codeReview),
        ("Đo xong #44 2 bộ (base 10/12).", .measure),
        ("Đã có báo cáo tổng kết lượt đo của #44.", .measure),
        ("Đã duyệt kế hoạch test cho #44: 2 bộ. Đang đo bản trước sửa trên main.", .measure),
    ])
    func messageGuess(message: String, tab: TicketTab) {
        #expect(TicketTab.forMessage(message) == tab)
    }

    @Test("Natural tab: a plan waiting or approved opens «Tổng quan» (its decision box holds «Ra lệnh code»), code runs open «Code & Review»")
    func naturalTab() {
        #expect(TicketTab.natural(for: Self.item(1, project: "a", state: .planReady)) == .overview)
        #expect(TicketTab.natural(for: Self.item(1, project: "a", state: .planApproved)) == .overview)
        #expect(TicketTab.natural(for: Self.item(1, project: "a", state: .working)) == .codeReview)
        #expect(TicketTab.natural(for: Self.item(1, project: "a", state: .resultReady)) == .codeReview)
    }

    @Test("Approving a plan moves the ticket from step 2 to step 3; every state but «Đã dừng» has one step")
    func stepOfState() {
        #expect(TicketStep.of(.planReady) == .plan)
        #expect(TicketStep.of(.planApproved) == .code)
        #expect(TicketStep.of(.working) == .code)
        #expect(TicketStep.of(.resultReady) == .review)
        #expect(TicketStep.of(.cancelled) == nil)
        for s in ItemState.allCases where s != .cancelled { #expect(TicketStep.of(s) != nil, "\(s)") }
    }
}
