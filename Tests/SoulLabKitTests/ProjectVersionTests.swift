import Foundation
import Testing
@testable import SoulLabKit

@Suite("Phiên bản: đọc, nâng, ghi")
struct ProjectVersionTests {
    @Test func bumpsKeepTheShape() throws {
        let two = ProjectVersion(numbers: [1, 0], prefix: "v", source: .tag("v1.0"))
        #expect(two.nextText(.major) == "v2.0")
        #expect(two.nextText(.minor) == "v1.1")
        #expect(two.nextText(.patch) == "v1.0.1")
        #expect(two.nextText(.none) == nil)
        let three = ProjectVersion(numbers: [1, 0, 0], prefix: "", source: .file("VERSION"))
        #expect(three.nextText(.patch) == "1.0.1")
        #expect(three.nextText(.minor) == "1.1.0")
        #expect(three.nextText(.major) == "2.0.0")
        let later = ProjectVersion(numbers: [1, 8, 4], prefix: "v", source: .tag("v1.8.4"))
        #expect(later.nextText(.minor) == "v1.9.0")
        #expect(later.nextText(.major) == "v2.0.0")
        #expect(later.nextText(.patch) == "v1.8.5")
    }

    @Test func parsesOnlyRealVersions() {
        #expect(ProjectVersion.parse("v1.8")?.numbers == [1, 8])
        #expect(ProjectVersion.parse("1.0.0")?.prefix == "")
        #expect(ProjectVersion.parse("V2.1")?.prefix == "V")
        #expect(ProjectVersion.parse("7") == nil)
        #expect(ProjectVersion.parse("release-1") == nil)
        #expect(ProjectVersion.parse("v1.2.3.4") == nil)
    }

    @Test func subjectGetsTheVersionPrefix() {
        #expect(ProjectVersion.subject("Add parser", with: "v1.9") == "v1.9: Add parser")
        #expect(ProjectVersion.subject("v1.8: Add parser", with: "v1.9") == "v1.9: Add parser")
        #expect(ProjectVersion.subject("1.8.1 - Fix", with: "1.8.2") == "1.8.2: Fix")
    }

    @Test func aVersionCanBeWrittenInAnotherWay() {
        let bySubject = ProjectVersion(numbers: [1, 8], prefix: "v", source: .commitSubject("abc"))
        #expect(bySubject.nativeMode == .commitSubject)
        #expect(bySubject.modes == [.tag, .commitSubject])
        let asTag = bySubject.writing(as: .tag)
        #expect(asTag.nextText(.patch) == "v1.8.1")
        #expect(asTag.effect(of: .patch, subject: "x", which: "commit này").hasPrefix("Gắn tag v1.8.1 lên commit này."))
        let byFile = ProjectVersion(numbers: [1, 0, 0], prefix: "", source: .file("VERSION"))
        #expect(byFile.modes == [.file, .tag, .commitSubject])
        #expect(byFile.writing(as: .file).source == .file("VERSION"))
        #expect(bySubject.writing(as: .file).nativeMode == .tag)   // nothing to edit: a tag
        #expect(byFile.writing(as: .commitSubject).effect(of: .patch, subject: "Fix", which: "commit này") == "Tiêu đề commit này thành “1.0.1: Fix”.")
    }

    @Test func effectSentenceSaysWhatChanges() {
        let bySubject = ProjectVersion(numbers: [1, 8], prefix: "v", source: .commitSubject("abc"))
        #expect(bySubject.effect(of: .minor, subject: "Add parser") == "Tiêu đề commit cuối thành “v1.9: Add parser”.")
        #expect(bySubject.effect(of: .none, subject: "x") == "")
        let byFile = ProjectVersion(numbers: [1, 0, 0], prefix: "", source: .file("package.json"))
        #expect(byFile.effect(of: .patch, subject: "x", which: "commit này") == "Sửa package.json: 1.0.0 → 1.0.1 trong commit này.")
        let byTag = ProjectVersion(numbers: [1, 0], prefix: "v", source: .tag("v1.0"))
        #expect(byTag.effect(of: .major, subject: "x").hasPrefix("Gắn tag v2.0 lên commit cuối."))
    }

    @Test func filesAreEditedAtTheVersionOnly() {
        #expect(ProjectVersion.replacing(old: "1.0.0", with: "1.0.1", inFile: "VERSION", content: "1.0.0\n") == "1.0.1\n")
        #expect(ProjectVersion.replacing(old: "1.0.0", with: "1.0.1", inFile: "VERSION", content: "2.0.0\n") == nil)
        let pkg = "{\n  \"name\": \"x\",\n  \"version\": \"1.0.0\",\n  \"dependencies\": {\"y\": {\"version\": \"1.0.0\"}}\n}"
        let out = ProjectVersion.replacing(old: "1.0.0", with: "1.1.0", inFile: "package.json", content: pkg)
        #expect(out?.contains("\"version\": \"1.1.0\",") == true)
        #expect(out?.contains("{\"version\": \"1.0.0\"}") == true)
        let toml = "[project]\nname = \"x\"\nversion = \"0.4.2\"\n"
        #expect(ProjectVersion.replacing(old: "0.4.2", with: "0.5.0", inFile: "pyproject.toml", content: toml)?.contains("version = \"0.5.0\"") == true)
        #expect(ProjectVersion.replacing(old: "1", with: "2", inFile: "README.md", content: "1") == nil)
    }

    static func git(_ args: [String], _ cwd: String) {
        _ = try? ProcessRunner.run(executable: GitInspector.gitBinary()!, arguments: ["-C", cwd, "-c", "user.name=t", "-c", "user.email=t@t"] + args)
    }

    static func repo(_ subjects: [String]) throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ver-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        git(["init", "-q", "-b", "main"], dir.path)
        for (i, s) in subjects.enumerated() {
            try "\(i)\n".write(toFile: dir.path + "/f.txt", atomically: true, encoding: .utf8)
            git(["add", "-A"], dir.path); git(["commit", "-q", "-m", s], dir.path)
        }
        return dir.path
    }

    @Test func detectionPrefersTagThenFileThenCommitSubject() throws {
        // Commit subjects only (the lab's own convention).
        let repo = try Self.repo(["init", "v1.7: pages", "polish", "v1.8: ecosystem", "tweak"])
        let bySubject = ProjectVersion.detect(repo: repo)
        #expect(bySubject?.text == "v1.8")
        if case .commitSubject = bySubject?.source {} else { Issue.record("expected commit subject source") }

        // A version file wins over subjects.
        try "2.3.0\n".write(toFile: repo + "/VERSION", atomically: true, encoding: .utf8)
        #expect(ProjectVersion.detect(repo: repo)?.text == "2.3.0")
        #expect(ProjectVersion.detect(repo: repo)?.source == .file("VERSION"))

        // A tag wins over both; the newest tag by version order.
        Self.git(["tag", "v0.9"], repo); Self.git(["tag", "v1.10"], repo); Self.git(["tag", "v1.2"], repo); Self.git(["tag", "nightly"], repo)
        let tagged = ProjectVersion.detect(repo: repo)
        #expect(tagged?.text == "v1.10")
        #expect(tagged?.source == .tag("v1.10"))

        #expect(ProjectVersion.detect(repo: try Self.repo(["plain", "commits"])) == nil)
    }

    @Test func proposalIsReadFromTheModelsAnswer() {
        let answer = #"""
        Here you go:
        {"subject":"Add log colours\n(ignored second line)","body":"Because the log was one block.","version":{"bump":"Minor","reason":"Thêm tính năng mới."}}
        """#
        let p = CommitProposal.parse(answer)
        #expect(p?.subject == "Add log colours")
        #expect(p?.body == "Because the log was one block.")
        #expect(p?.bump == .minor)
        #expect(p?.reason == "Thêm tính năng mới.")
        #expect(CommitProposal.parse(#"{"subject":"X"}"#)?.bump == ProjectVersion.Bump.none)
        #expect(CommitProposal.parse(#"{"subject":"X","version":{"bump":"huge"}}"#)?.bump == ProjectVersion.Bump.none)
        #expect(CommitProposal.parse("no json") == nil)
        #expect(CommitProposal.parse(#"{"subject":"  "}"#) == nil)
        // The commit split carries the same block next to its commit list.
        #expect(CommitProposal.version(from: #"{"commits":[],"version":{"bump":"patch","reason":"Sửa lỗi."}}"#).bump == .patch)
        #expect(CommitProposal.version(from: #"{"commits":[]}"#).bump == ProjectVersion.Bump.none)
    }

    @Test func tagsAreCreatedOnceAndRemoved() throws {
        let repo = try Self.repo(["one"])
        #expect(CommitGit.createTag(repo: repo, name: "v1.1", message: "Add things").ok)
        #expect(CommitGit.tagExists(repo: repo, name: "v1.1"))
        #expect(CommitGit.createTag(repo: repo, name: "v1.1", message: "again").ok == false)
        #expect(ProjectVersion.detect(repo: repo)?.source == .tag("v1.1"))
        CommitGit.deleteTag(repo: repo, name: "v1.1")
        #expect(!CommitGit.tagExists(repo: repo, name: "v1.1"))
        // No remote: nothing to push to, no tags to report.
        #expect(CommitGit.unpushedVersionTags(repo: repo).isEmpty)
        #expect(CommitGit.remoteName(repo: repo) == nil)
    }

    @Test func aPlainCommitIsRevertedWithoutAParentChoice() throws {
        let repo = try Self.repo(["base"])
        try "changed\n".write(toFile: repo + "/f.txt", atomically: true, encoding: .utf8)
        Self.git(["add", "-A"], repo); Self.git(["commit", "-q", "-m", "v1.1: change"], repo)
        let head = TweakRunner.headCommit(repo: repo)
        #expect(TweakRunner.revert(repo: repo, mergeCommit: head, message: "back").ok)
        #expect(try String(contentsOfFile: repo + "/f.txt", encoding: .utf8) == "0\n")
    }
}
