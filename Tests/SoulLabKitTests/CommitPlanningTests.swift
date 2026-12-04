import Foundation
import Testing
@testable import SoulLabKit

@Suite("Commit: tiêu đề, số dòng, phụ thuộc, push, hoàn tác")
struct CommitPlanningTests {
    @Test func messageSplitsIntoSubjectAndBodyAndBack() {
        let m = CommitMessage(raw: "Add parser\n\nWhy: the log was one block.\nSecond line.\n")
        #expect(m.subject == "Add parser")
        #expect(m.body == "Why: the log was one block.\nSecond line.")
        #expect(m.raw == "Add parser\n\nWhy: the log was one block.\nSecond line.")
        #expect(CommitMessage(raw: "Only subject").raw == "Only subject")
        #expect(CommitMessage(raw: "").isEmpty)
        #expect(CommitMessage(subject: String(repeating: "a", count: 73)).subjectTooLong)
        #expect(!CommitMessage(subject: String(repeating: "a", count: 72)).subjectTooLong)
        var edited = m
        edited.subject = "Add log parser"
        #expect(edited.raw.hasPrefix("Add log parser\n\nWhy"))
    }

    @Test func numstatAndLineCount() {
        let stats = CommitPlanning.parseNumstat("12\t3\tSources/A.swift\n-\t-\timage.png\n0\t5\tdir/with space.swift\n")
        #expect(stats["Sources/A.swift"] == .init(added: 12, removed: 3))
        #expect(stats["image.png"] == .init(added: 0, removed: 0))
        #expect(stats["dir/with space.swift"] == .init(added: 0, removed: 5))
        #expect(CommitPlanning.lineCount(of: "a\nb\n") == 2)
        #expect(CommitPlanning.lineCount(of: "a\nb") == 2)
        #expect(CommitPlanning.lineCount(of: "") == 0)
    }

    @Test func declaredTypesAreFound() {
        let src = """
        import Foundation
        public enum LogKind: Sendable { case a }
        public struct LogLines {}
        final class Helper {}
        // struct Commented
        let x = "struct NotAType"
        protocol Ab {}
        """
        #expect(CommitPlanning.declaredTypes(in: src) == ["LogKind", "LogLines", "Helper"])
        // Nested types are not file-level names.
        #expect(CommitPlanning.declaredTypes(in: "public enum Outer {\n    public struct Result {}\n    enum Failure: Error {}\n}") == ["Outer"])
    }

    @Test func aCommitThatLeansOnANewFileOfAnotherIsFlagged() {
        let files = [
            "Sources/Kit/LogLines.swift": "public enum LogLines { static func classify() {} }",
            "Sources/App/AutoScrollLog.swift": "struct AutoScrollLog { let k = LogLines.classify }",
            "Sources/App/Other.swift": "struct Other { let n = 1 }",
            "Sources/Kit/Existing.swift": "struct Existing {}",
            "Sources/App/UsesExisting.swift": "struct UsesExisting { let e = Existing() }",
        ]
        let groups: [(id: String, files: [String])] = [
            ("view", ["Sources/App/AutoScrollLog.swift", "Sources/App/Other.swift", "Sources/App/UsesExisting.swift"]),
            ("kit", ["Sources/Kit/LogLines.swift"]),
        ]
        let deps = CommitPlanning.dependencies(groups: groups, newFiles: ["Sources/Kit/LogLines.swift", "Sources/App/AutoScrollLog.swift"],
                                               read: { files[$0] })
        #expect(deps["view"] == ["dùng `LogLines` khai báo ở commit 2"])
        #expect(deps["kit"] == nil)
        // A name in a comment or a string is not a use.
        let quiet = CommitPlanning.dependencies(
            groups: [("a", ["A.swift"]), ("b", ["B.swift"])], newFiles: ["B.swift"],
            read: { ["A.swift": "struct A { // uses Widget later\n let s = \"Widget\" }", "B.swift": "struct Widget {}"][$0] })
        #expect(quiet.isEmpty)
        // Same commit: nothing to say.
        let one = CommitPlanning.dependencies(groups: [("all", Array(files.keys))], newFiles: Set(files.keys), read: { files[$0] })
        #expect(one.isEmpty)
    }

    static func git(_ args: [String], _ cwd: String) {
        _ = try? ProcessRunner.run(executable: GitInspector.gitBinary()!, arguments: ["-C", cwd, "-c", "user.name=t", "-c", "user.email=t@t"] + args)
    }

    @Test func undoKeepsTheFilesAndRefusesWhatItShouldNot() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("commitgit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let repo = dir.path
        Self.git(["init", "-q", "-b", "main"], repo)
        try "a\n".write(toFile: repo + "/f.txt", atomically: true, encoding: .utf8)
        Self.git(["add", "-A"], repo); Self.git(["commit", "-q", "-m", "first"], repo)
        // The first commit has no parent: undo refuses.
        let first = try ProcessRunner.run(executable: GitInspector.gitBinary()!, arguments: ["-C", repo, "rev-parse", "--short", "HEAD"]).stdout
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(CommitGit.undoLast(repo: repo, expectedShort: first).ok == false)

        try "b\n".write(toFile: repo + "/f.txt", atomically: true, encoding: .utf8)
        try "new\n".write(toFile: repo + "/n.txt", atomically: true, encoding: .utf8)
        Self.git(["add", "-A"], repo); Self.git(["commit", "-q", "-m", "second"], repo)
        let second = try ProcessRunner.run(executable: GitInspector.gitBinary()!, arguments: ["-C", repo, "rev-parse", "--short", "HEAD"]).stdout
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Not the latest commit: refused.
        #expect(CommitGit.undoLast(repo: repo, expectedShort: first).ok == false)
        #expect(CommitGit.ahead(repo: repo) == nil)
        #expect(CommitGit.push(repo: repo).ok == false)

        let undone = CommitGit.undoLast(repo: repo, expectedShort: second)
        #expect(undone.ok)
        #expect(try String(contentsOfFile: repo + "/f.txt", encoding: .utf8) == "b\n")
        #expect(try String(contentsOfFile: repo + "/n.txt", encoding: .utf8) == "new\n")
        let status = try ProcessRunner.run(executable: GitInspector.gitBinary()!, arguments: ["-C", repo, "status", "--porcelain"]).stdout
        #expect(status.contains(" M f.txt"))
        #expect(status.contains("?? n.txt"))
    }
}
