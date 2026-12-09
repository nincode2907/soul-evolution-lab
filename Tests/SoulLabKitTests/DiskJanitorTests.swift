import Foundation
import Testing
@testable import SoulLabKit

@Suite("Dọn đĩa: bản preview của yêu cầu đã xong, log cũ")
struct DiskJanitorTests {
    static func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("janitor-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func request(_ id: Int, _ state: TweakState) -> TweakRequest {
        var r = TweakRequest(id: id, kind: .change, lane: .quick, laneReason: "", items: [], projectId: "p")
        r.state = state
        return r
    }

    @Test func keepsPreviewOnlyWhileWorkingOrAwaitingOwner() throws {
        let store = TweakStore(dir: Self.tempDir())
        let states: [TweakState] = [.ready, .working, .checking, .applied, .rejected, .ticketed, .rolledBack, .failed]
        let requests = states.enumerated().map { Self.request($0.offset + 1, $0.element) }
        for r in requests {
            let folder = store.folder(for: r.id)
            try Data(repeating: 1, count: 100).write(to: folder.appendingPathComponent(DiskJanitor.previewFileName))
            try Data("ảnh".utf8).write(to: folder.appendingPathComponent("before.png"))
        }

        let freed = DiskJanitor.prunePreviews(store: store, requests: requests)

        #expect(freed == 500)
        for r in requests {
            let folder = store.dir.appendingPathComponent("t\(r.id)")
            let kept = FileManager.default.fileExists(atPath: folder.appendingPathComponent(DiskJanitor.previewFileName).path)
            #expect(kept == DiskJanitor.needsPreview(r.state), "t\(r.id) \(r.state)")
            #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("before.png").path), "ảnh trước/sau phải còn")
        }
    }

    @Test func missingPreviewFolderIsNotCreated() {
        let store = TweakStore(dir: Self.tempDir())
        #expect(DiskJanitor.prunePreviews(store: store, requests: [Self.request(9, .applied)]) == 0)
        #expect(!FileManager.default.fileExists(atPath: store.dir.appendingPathComponent("t9").path))
    }

    @Test func deletesOnlyLogsOlderThanRetention() throws {
        let dir = Self.tempDir()
        let now = Date()
        func write(_ name: String, daysAgo: Double) throws {
            let url = dir.appendingPathComponent(name)
            try Data(repeating: 0, count: 10).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-daysAgo * 86_400)], ofItemAtPath: url.path)
        }
        try write("job-old.log", daysAgo: 31)
        try write("job-new.log", daysAgo: 29)
        try write("notes-old.txt", daysAgo: 90)

        #expect(DiskJanitor.pruneLogs(logsDir: dir, olderThan: 30, now: now) == 10)
        let left = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        #expect(left == ["job-new.log", "notes-old.txt"])
    }
}
