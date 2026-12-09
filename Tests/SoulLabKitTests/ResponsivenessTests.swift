import Foundation
import Testing
@testable import SoulLabKit

/// Opening a ticket with a worktree froze the window (07/12/2026): each `git` call made from the view cost ~120 ms because the runner polled
/// every 50 ms and then spun the run loop, and the run loop re-entered SwiftUI mid-update and aborted the app.
@Suite("Phản hồi: lệnh con không làm đứng cửa sổ")
struct ResponsivenessTests {
    @Test("A short command returns when it ends, not on the next 50 ms tick")
    func shortCommandReturnsAtOnce() throws {
        _ = try ProcessRunner.run(executable: "/usr/bin/true", arguments: [])   // warm-up
        let t = Date()
        for _ in 0..<20 { _ = try ProcessRunner.run(executable: "/usr/bin/true", arguments: []) }
        let each = Date().timeIntervalSince(t) * 1000 / 20
        // Was ~120 ms per call; spawning `true` is a few ms. 60 ms leaves room for a loaded machine.
        #expect(each < 60, "mỗi lệnh ngắn tốn \(Int(each)) ms")
    }

    @Test("The deadline still stops a command that runs past it, and the exit code says so")
    func deadlineStillEnforced() throws {
        let t = Date()
        let out = try ProcessRunner.run(executable: "/bin/sleep", arguments: ["30"], timeoutSeconds: 1, killGraceSeconds: 1)
        #expect(Date().timeIntervalSince(t) < 4)
        #expect(out.exitCode != 0)
    }

    @Test("HEAD of a repo is remembered for a moment, and read again after invalidation or a new commit")
    func headCache() {
        let sb = Sandbox()
        let repo = sb.makeRepo()
        GitInspector.invalidateHeadCache()
        let first = GitInspector.headCommitCached(repoPath: repo)
        #expect(first != nil)
        sb.commit(repo, file: "app/B.php", text: "<?php\n", message: "two")
        #expect(GitInspector.headCommitCached(repoPath: repo) == first, "trong 3 giây dùng bản nhớ")
        GitInspector.invalidateHeadCache()
        let second = GitInspector.headCommitCached(repoPath: repo)
        #expect(second != nil && second != first)
        #expect(second == GitInspector.headCommit(repoPath: repo))
    }

    @Test("A step knows when it started and how long it took")
    func stepClock() {
        var req = TweakRequest(id: 1, kind: .change, lane: .quick, laneReason: "", items: [], projectId: "p")
        req.setStep("apply.build", "Build app", .running)
        #expect(req.steps[0].startedAt != nil && req.steps[0].seconds == nil)
        req.steps[0].startedAt = Date().addingTimeInterval(-42)
        req.setStep("apply.build", "Build app", .running, "vẫn chạy")           // a detail update must not restart the clock
        #expect(req.steps[0].startedAt.map { Date().timeIntervalSince($0) > 41 } == true)
        req.setStep("apply.build", "Build app", .done)
        #expect(req.steps[0].seconds == 42)
        // A request saved before this change has no clock and still decodes.
        let old = #"{"id":"x","title":"t","status":"done","detail":""}"#
        #expect((try? JSONDecoder().decode(TweakStep.self, from: Data(old.utf8)))?.seconds == nil)
    }
}
