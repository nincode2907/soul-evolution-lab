import Foundation
import Testing
@testable import SoulLabKit

@Suite("Hạn mức của model: chỉ khi CLI thật sự báo, không phải khi lab dừng vì hết giờ")
struct WorkerLimitTests {
    /// The end of #33's code run (09/12/2026): a warning at 77% of the week, ids with «429» in them, then the lab's deadline.
    static let ticket33 = """
    {"type":"rate_limit_event","rate_limit_info":{"status":"allowed_warning","resetsAt":1796853600,"rateLimitType":"seven_day","utilization":0.77}}
    {"type":"user","message":{"content":[{"type":"tool_result","content":"quota = load_quota(); // 429 retries exhausted"}]}}
    {"type":"tool_progress","tool_use_id":"toolu_01HE62hrBqCXxRWFkCFCsBzJ-heartbeat-14","elapsed_time_seconds":450,"uuid":"a0780429-ae88"}

    [My Lab] Hết giờ 3600 giây: dừng tiến trình.
    {"type":"system","subtype":"task_notification","status":"stopped","summary":"Rebuild tests with in-container target dir"}
    """

    @Test func aRunStoppedAtTheDeadlineIsNotALimit() {
        #expect(WorkerAdapter.limitSignal(stdout: Self.ticket33, stderr: "", timedOut: true) == nil)
        // Even without the flag: a warning, code the AI read and ids are not the end of the run.
        #expect(WorkerAdapter.limitSignal(stdout: Self.ticket33, stderr: "", timedOut: false) == nil)
    }

    @Test func whatACLISaysWhenTheLimitIsHit() {
        let rejected = #"{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":1796853600,"rateLimitType":"seven_day"}}"#
        #expect(WorkerAdapter.limitSignal(stdout: rejected, stderr: "", timedOut: false) == "hạn mức seven_day của model đã hết")
        let result = #"{"type":"result","subtype":"success","is_error":true,"result":"Claude AI usage limit reached|1796853600"}"#
        #expect(WorkerAdapter.limitSignal(stdout: "x\n" + result, stderr: "", timedOut: false)?.contains("usage limit") == true)
        #expect(WorkerAdapter.limitSignal(stdout: "", stderr: "ERROR: 429 Too Many Requests", timedOut: false)?.contains("too many requests") == true)
        #expect(WorkerAdapter.limitSignal(stdout: "", stderr: "error: build failed", timedOut: false) == nil)
    }

    @Test func aTimedOutRunSaysSoAndHowToGoOn() {
        let r = WorkerRunResult(ok: false, text: "", tokensIn: 0, tokensOut: 0, durationMs: 3_603_926, exitCode: 143, logPath: "", limitSuspected: false, timedOut: true)
        #expect(ImprovementEngine.failNote(r, "Worker thực thi lỗi") == "AI chạy quá 60 phút nên lab dừng. Phần đã làm còn trong worktree: bấm «Code tiếp» để làm nốt.")
        let failed = WorkerRunResult(ok: false, text: "", tokensIn: 0, tokensOut: 0, durationMs: 10, exitCode: 2, logPath: "", limitSuspected: false)
        #expect(ImprovementEngine.failNote(failed, "Worker thực thi lỗi") == "Worker thực thi lỗi (exit 2)")
    }

    @Test func aDeadlineStopsTheWholeTreeAndSaysItTimedOut() throws {
        // `sh -c 'sleep 30 & wait'`: the sleep is a child of the shell; it must not outlive the run.
        let marker = "sleep 3\(Int.random(in: 1000...9999)).25"
        let out = try ProcessRunner.run(executable: "/bin/sh", arguments: ["-c", "\(marker) & wait"], cwd: nil, timeoutSeconds: 1)
        #expect(out.timedOut)
        Thread.sleep(forTimeInterval: 0.5)
        let left = try ProcessRunner.run(executable: "/usr/bin/pgrep", arguments: ["-f", marker], cwd: nil, timeoutSeconds: 5)
        #expect(left.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
}
