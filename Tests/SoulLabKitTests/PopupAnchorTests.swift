import Foundation
import Testing
@testable import SoulLabKit

@Suite("Chế độ sửa trong popup")
struct PopupAnchorTests {
    @Test func wholePopupIsItsOwnRegionNotTheWindow() {
        let a = EditAnchor(id: EditAnchor.wholePopupId("idea-room"), title: "Cả phòng ý tưởng",
                           file: "SoulEvolutionLab/Views/IdeaRoomSheet.swift", line: 44)
        #expect(a.id == "popup.idea-room")
        #expect(a.isWholePopup)
        #expect(!a.isWholeWindow)
        #expect(!a.isSlot)
    }

    @Test func wholePopupTakesTheQuickLaneLikeAnyRegion() {
        // The popup's file is where its changes land: unlike the whole main window it is not forced into a ticket.
        let a = EditAnchor(id: EditAnchor.wholePopupId("plan-room"), title: "Cả phòng kế hoạch",
                           file: "SoulEvolutionLab/Views/PlanRoomSheet.swift", line: 136)
        let lane = TweakContext.suggestLane(kind: .change, items: [TweakItem(anchor: a, text: "nút to hơn")]).lane
        #expect(lane == .quick)
    }
}
