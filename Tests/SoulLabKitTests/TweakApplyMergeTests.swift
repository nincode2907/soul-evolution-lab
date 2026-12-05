import Foundation
import Testing
@testable import SoulLabKit

@Suite("Áp dụng bản vá khi mã của lab đã đổi từ lúc sửa")
struct TweakApplyMergeTests {
    private func repo() throws -> (dir: String, git: ([String]) -> String) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tam-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let git: ([String]) -> String = { TweakRunner.trimmed(TweakRunner.git($0, cwd: dir)) }
        _ = git(["init", "-q", "-b", "main"]); _ = git(["config", "user.email", "t@t"]); _ = git(["config", "user.name", "t"])
        return (dir, git)
    }

    private func write(_ dir: String, _ name: String, _ text: String) throws {
        try text.write(toFile: dir + "/" + name, atomically: true, encoding: .utf8)
    }

    private let lines = (1...30).map { "line \($0)" }

    /// Base → the request's branch changes the top; meanwhile the repo (uncommitted) changes the bottom of the same file.
    private func setup(conflict: Bool) throws -> (dir: String, base: String, git: ([String]) -> String) {
        let (dir, git) = try repo()
        try write(dir, "A.swift", lines.joined(separator: "\n") + "\n")
        _ = git(["add", "-A"]); _ = git(["commit", "-qm", "base"])
        let base = git(["rev-parse", "HEAD"])
        _ = git(["checkout", "-q", "-b", "tweak/t1"])
        var mine = lines; mine[1] = "line 2 — sửa bởi yêu cầu"
        try write(dir, "A.swift", mine.joined(separator: "\n") + "\n")
        try write(dir, "New.swift", "struct New {}\n")
        _ = git(["add", "-A"]); _ = git(["commit", "-qm", "tweak"])
        _ = git(["checkout", "-q", "main"])
        var theirs = lines
        if conflict { theirs[1] = "line 2 — sếp sửa tay" } else { theirs[27] = "line 28 — sếp sửa tay" }
        try write(dir, "A.swift", theirs.joined(separator: "\n") + "\n")
        return (dir, base, git)
    }

    @Test func changesElsewhereInTheSameFileAreMergedAndCanBeTakenBack() throws {
        let (dir, base, git) = try setup(conflict: false)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let patch = URL(fileURLWithPath: dir + "/../\(UUID().uuidString).patch")
        let r = TweakRunner.applyPatch(repo: dir, base: base, branch: "tweak/t1", patchFile: patch)
        #expect(r.ok, "\(r.error)")
        let a = try String(contentsOfFile: dir + "/A.swift", encoding: .utf8)
        #expect(a.contains("line 2 — sửa bởi yêu cầu") && a.contains("line 28 — sếp sửa tay"))
        #expect(FileManager.default.fileExists(atPath: dir + "/New.swift"))
        #expect(git(["diff", "--cached", "--name-only"]).isEmpty)          // the repo's index is not touched
        // «Quay lại» takes exactly the request's change back, the owner's edit stays.
        let back = TweakRunner.revertPatch(repo: dir, patchFile: patch.path)
        #expect(back.ok, "\(back.error)")
        let b = try String(contentsOfFile: dir + "/A.swift", encoding: .utf8)
        #expect(!b.contains("sửa bởi yêu cầu") && b.contains("line 28 — sếp sửa tay"))
        #expect(!FileManager.default.fileExists(atPath: dir + "/New.swift"))
    }

    @Test func theSameLinesChangedOnBothSidesAreRefusedWithoutTouchingFiles() throws {
        let (dir, base, _) = try setup(conflict: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let before = try String(contentsOfFile: dir + "/A.swift", encoding: .utf8)
        let patch = URL(fileURLWithPath: dir + "/../\(UUID().uuidString).patch")
        let r = TweakRunner.applyPatch(repo: dir, base: base, branch: "tweak/t1", patchFile: patch)
        #expect(!r.ok)
        #expect(r.error.contains("A.swift"))
        #expect(r.error.contains("Thử lại") || r.error.contains("Làm lại"))
        #expect(try String(contentsOfFile: dir + "/A.swift", encoding: .utf8) == before)
        #expect(!FileManager.default.fileExists(atPath: dir + "/New.swift"))
    }
}
