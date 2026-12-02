import Foundation
import Testing
@testable import SoulLabKit

@Suite("A run always ends and says where it is")
struct RunProgressTests {
    @Test("A CLI that ignores SIGTERM past its deadline is killed, and the log says why")
    func ignoresTermIsKilled() throws {
        let box = Sandbox()
        try FileManager.default.createDirectory(at: box.root, withIntermediateDirectories: true)
        let log = box.root.appendingPathComponent("job.log")
        let start = Date()
        let out = try ProcessRunner.run(
            executable: "/bin/sh", arguments: ["-c", "trap '' TERM; echo started; exec sleep 60"],
            timeoutSeconds: 1, liveLogURL: log, killGraceSeconds: 1
        )
        #expect(Date().timeIntervalSince(start) < 15, "the run returns instead of waiting for the process forever")
        #expect(out.exitCode != 0)
        let text = try String(contentsOf: log, encoding: .utf8)
        #expect(text.contains("started"))
        #expect(text.contains("Hết giờ 1 giây"))
        #expect(text.contains("SIGKILL"))
    }

    @Test("At launch a ticket left «Đang lập kế hoạch» goes to «Lỗi» with a note; others keep their state")
    func interruptedItemsRecover() throws {
        let box = Sandbox()
        let db = try LabDatabase(path: ":memory:")
        try db.upsertProject(Project(id: "soulcore", name: "SoulCore", repoPath: "/tmp/sc"))
        let stuck = try db.createItem(projectId: "soulcore", title: "Cải tiến", summary: "", kind: .fix)
        try db.transitionItem(id: stuck.id, to: .planning, actor: "owner")
        let draft = try db.createItem(projectId: "soulcore", title: "Nháp", summary: "", kind: .fix)

        let recovered = ImprovementEngine(paths: box.paths, db: db).recoverInterruptedItems()

        #expect(recovered.map(\.id) == [stuck.id])
        #expect(try db.getItem(id: stuck.id).state == .failed)
        #expect(try db.getItem(id: draft.id).state == .draft)
        let notes = try db.listItemEvents(itemId: stuck.id).map(\.note)
        #expect(notes.contains { $0.contains("My Lab đã tắt") && $0.contains("Đang lập kế hoạch") })
    }
}
