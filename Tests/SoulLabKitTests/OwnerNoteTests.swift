import Foundation
import Testing
@testable import SoulLabKit

@Suite("Owner's note: an order or adjustment in his own words reaches the model and the history")
struct OwnerNoteTests {
    static func setup() throws -> (box: Sandbox, db: LabDatabase, engine: ImprovementEngine, project: Project, item: ImprovementItem) {
        let box = Sandbox()
        let db = try LabDatabase(path: ":memory:")
        let project = Project(id: "p", name: "P", repoPath: box.makeRepo())
        try db.upsertProject(project)
        let item = try db.createItem(projectId: project.id, title: "Sửa X", summary: "Mô tả", kind: .fix)
        return (box, db, ImprovementEngine(paths: box.paths, db: db), project, item)
    }

    @Test("The brief carries the note as an instruction below the invariants, and marks the packet as having owner text")
    func briefCarriesNote() throws {
        let w = try Self.setup()
        let plain = try BriefBuilder.buildAndWritePacket(paths: w.box.paths, project: w.project, item: w.item, role: .implement, evidence: [])
        #expect(!plain.content.contains("Sếp dặn thêm") && !plain.hasOwnerText)

        let noted = try BriefBuilder.buildAndWritePacket(paths: w.box.paths, project: w.project, item: w.item, role: .implement, evidence: [],
                                                         ownerNote: "  Làm phần A trước, chưa đụng B.  ")
        #expect(noted.hasOwnerText)
        #expect(noted.content.contains("## Sếp dặn thêm"))
        #expect(noted.content.contains("Làm phần A trước, chưa đụng B."))
        #expect(noted.content.contains("KHÔNG được vượt các bất biến"), "an order never outranks the invariants, the project's rules or forbidden paths")
        let inv = try #require(noted.content.range(of: "Sếp dặn thêm"))
        #expect(noted.content.distance(from: noted.content.startIndex, to: inv.lowerBound) > 200, "the note comes after the fixed blocks")
    }

    @Test("A blank note adds nothing")
    func blankNote() throws {
        let w = try Self.setup()
        let b = try BriefBuilder.buildAndWritePacket(paths: w.box.paths, project: w.project, item: w.item, role: .propose, evidence: [], ownerNote: " \n ")
        #expect(!b.content.contains("Sếp dặn thêm") && !b.hasOwnerText)
    }

    @Test("Adjusting a plan: the packet holds the current plan and the note, so the model edits instead of starting over")
    func adjustingPlanPacket() throws {
        let w = try Self.setup()
        let first = try w.engine.preparePlanPacket(project: w.project, item: w.item, provider: .claude, model: "m")
        #expect(!first.content.contains("Kế hoạch hiện tại"), "no plan yet: nothing to adjust")

        _ = try w.db.savePlan(projectId: w.project.id, itemId: w.item.id, mode: .single, cardText: "KẾ HOẠCH CŨ: sửa A và B", tokenCap: 1000)
        let again = try w.engine.preparePlanPacket(project: w.project, item: w.item, provider: .claude, model: "m")
        #expect(!again.content.contains("KẾ HOẠCH CŨ"), "no note: planning again starts as before")

        let adjusted = try w.engine.preparePlanPacket(project: w.project, item: w.item, provider: .claude, model: "m", ownerNote: "Bỏ phần B")
        #expect(adjusted.content.contains("KẾ HOẠCH CŨ: sửa A và B"))
        #expect(adjusted.content.contains("Bỏ phần B"))
        #expect(adjusted.content.contains("không viết lại từ đầu"))
        #expect(adjusted.packet.hasOwnerText)
    }

    @Test("Approving with a note records it word for word in the ticket history; without a note nothing extra is recorded")
    func approveRecordsNote() throws {
        let w = try Self.setup()
        let plan = try w.db.savePlan(projectId: w.project.id, itemId: w.item.id, mode: .single, cardText: "KH", tokenCap: 1000)
        try w.db.transitionItem(id: w.item.id, to: .planning, actor: "owner")
        try w.db.transitionItem(id: w.item.id, to: .planReady, actor: "engine", currentPlanId: plan.id)

        try w.engine.approvePlan(item: try w.db.getItem(id: w.item.id), plan: plan, ownerNote: "Giữ nguyên tên hàm cũ")
        #expect(try w.db.getItem(id: w.item.id).state == .planApproved)
        let notes = try w.db.listItemEvents(itemId: w.item.id).filter { $0.actor == "owner" }.map(\.note)
        #expect(notes.contains { $0.contains("Sếp dặn thêm khi duyệt kế hoạch v") && $0.contains("Giữ nguyên tên hàm cũ") })

        let w2 = try Self.setup()
        let plan2 = try w2.db.savePlan(projectId: w2.project.id, itemId: w2.item.id, mode: .single, cardText: "KH", tokenCap: 1000)
        try w2.db.transitionItem(id: w2.item.id, to: .planning, actor: "owner")
        try w2.db.transitionItem(id: w2.item.id, to: .planReady, actor: "engine", currentPlanId: plan2.id)
        try w2.engine.approvePlan(item: try w2.db.getItem(id: w2.item.id), plan: plan2)
        #expect(!(try w2.db.listItemEvents(itemId: w2.item.id)).contains { $0.note.contains("Sếp dặn thêm") })
    }
}
