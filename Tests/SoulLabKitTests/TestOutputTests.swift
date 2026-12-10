import Foundation
import Testing
@testable import SoulLabKit

@Suite("Test của project không phải Soul: đọc bằng công cụ của chính nó")
struct TestOutputTests {
    @Test func summaryLinesOfCommonTools() {
        #expect(TestOutput.summary("Building…\n✔ Test a passed\n✔ Test run with 176 tests passed after 9.8 seconds.\n") == "✔ Test run with 176 tests passed after 9.8 seconds.")
        #expect(TestOutput.summary("Test Suite 'All tests' failed.\n\t Executed 12 tests, with 2 failures (0 unexpected) in 0.3 seconds\n").hasPrefix("Executed 12 tests, with 2 failures"))
        #expect(TestOutput.summary("collected 5 items\n\n===== 4 passed, 1 failed in 0.42s =====\n") == "===== 4 passed, 1 failed in 0.42s =====")
        #expect(TestOutput.summary("Tests:       1 failed, 9 passed, 10 total\nTime: 2s\n") == "Tests:       1 failed, 9 passed, 10 total")
        #expect(TestOutput.summary("running 3 tests\ntest result: ok. 3 passed; 0 failed; 0 ignored\n") == "test result: ok. 3 passed; 0 failed; 0 ignored")
        #expect(TestOutput.summary("=== RUN TestX\n--- PASS: TestX\nok  \tgithub.com/a/b\t0.01s\n").hasPrefix("ok"))
        #expect(TestOutput.summary("something\nlast words\n\n") == "last words")
        #expect(TestOutput.summary("") == "(không in gì)")
    }

    /// Lingora #34: six rounds saw only «rust: TRƯỢT (exit 1)»; it was `cargo fmt --check`, so clippy and the tests never ran.
    @Test func aFailedCommandShowsItsErrorsAndItsTail() {
        let noise = (1...40).map { "   Compiling crate\($0) v0.1.0" }.joined(separator: "\n")
        let out = "\u{1B}[1m\u{1B}[31merror[E0308]\u{1B}[0m: mismatched types\n --> src/a.rs:3:5\n" + noise + "\nerror: could not compile `server`"
        let ex = TestOutput.failureExcerpt(out, tailLines: 5)
        #expect(ex.hasPrefix("error[E0308]: mismatched types\n --> src/a.rs:3:5\n…\n"))   // colour codes gone, the early error kept
        #expect(ex.contains("…\n"))
        #expect(ex.hasSuffix("error: could not compile `server`"))
        #expect(!ex.contains("crate1 "))
        #expect(TestOutput.failureExcerpt("Diff in /src/a.rs at line 3:\n-  x\n+ x\n") == "Diff in /src/a.rs at line 3:\n-  x\n+ x")
        #expect(TestOutput.failureExcerpt("\n\n") == "(lệnh không in gì)")
        #expect(TestOutput.failureExcerpt(String(repeating: "x", count: 5000), maxChars: 100).count == 101)
    }

    @Test func theCardAndTheNextCoderSeeWhatAFailedCheckPrinted() {
        let out = CommandOutput(exitCode: 1, stdout: "Diff in /src/main.rs at line 9:", stderr: "", durationMs: 10)
        let lines = ImprovementEngine.failedVerifyLines(name: "rust", output: out, logPath: "/a/item-34-r1-verify-rust.log")
        #expect(lines.hasPrefix("rust: TRƯỢT (exit 1) · log đủ: /a/item-34-r1-verify-rust.log\n```\nDiff in /src/main.rs at line 9:\n```"))
        var late = out; late.timedOut = true
        #expect(ImprovementEngine.failedVerifyLines(name: "rust", output: late, logPath: nil).hasPrefix("rust: TRƯỢT (hết 600 giây"))
        #expect(ImprovementEngine.failedVerifyLines(name: "web", output: nil, logPath: nil) == "web: TRƯỢT (lab không chạy được lệnh)")

        let brief = ImprovementEngine.failedChecksBrief("web: ĐẠT\n" + lines)
        #expect(brief.hasPrefix("Lệnh kiểm của lab TRƯỢT ở vòng trước."))
        #expect(brief.contains("Diff in /src/main.rs"))
        #expect(ImprovementEngine.failedChecksBrief("rust: ĐẠT\nweb: ĐẠT").isEmpty)
    }

    @Test func passOrFailComesFromTheExitCode() {
        #expect(TestOutput.passed("whatever", exitCode: 0))
        #expect(!TestOutput.passed("Test run with 3 tests passed", exitCode: 1))
        // Pasted output has no exit code: the summary line decides.
        #expect(TestOutput.passed("✔ Test run with 176 tests passed after 9.8 seconds.", exitCode: nil))
        #expect(!TestOutput.passed("✘ Test run with 176 tests failed after 9.8 seconds with 1 issue.", exitCode: nil))
        #expect(TestOutput.passed("Executed 12 tests, with 0 failures (0 unexpected)", exitCode: nil))
        #expect(!TestOutput.passed("no summary at all", exitCode: nil))
        #expect(TestOutput.failures("✘ Test \"a\" failed\nok line\nFoo.swift:1:1: error: boom\n") == ["✘ Test \"a\" failed", "Foo.swift:1:1: error: boom"])
    }

    @Test func theRunIsNamedAfterTheProjectsOwnCommand() {
        let soul = Project(id: "soulcore", name: "SoulCore", repoPath: "/tmp/s", plugins: ["evolution"])
        let lab = Project(id: "my-lab", name: "My Lab", repoPath: "/tmp/l")
        #expect(RoundConfig.testLabel(project: soul, command: "docker run …") == "PHPUnit")
        #expect(RoundConfig.testLabel(project: lab, command: "swift test") == "Test (swift test)")
        #expect(RoundConfig.testLabel(project: lab, command: "") == "Test")
        #expect(RoundConfig.testLabel(project: lab, command: String(repeating: "x", count: 60)).hasSuffix("…)"))
    }

    @Test func anotherProjectsRunIsRecordedByExitCodeAndTheReviewerIsNotToldAboutPHPUnit() throws {
        let box = Sandbox()
        let db = try LabDatabase(path: ":memory:")
        let project = Project(id: "my-lab", name: "My Lab", repoPath: box.makeRepo())
        try db.upsertProject(project)
        let item = try db.createItem(projectId: project.id, title: "Sửa X", summary: "", kind: .fix)
        let engine = ImprovementEngine(paths: box.paths, db: db)

        // No test command of its own: no line for the reviewer (its build/test commands are in the result card).
        #expect(engine.testEvidenceText(project: project, item: item, head: "abc").isEmpty)

        let ok = try engine.recordTestOutput(project: project, item: item, output: "✔ Test run with 5 tests passed after 1 seconds.", exitCode: 0, commit: "abc1234")
        #expect(ok.status == .ok)
        #expect(ok.summary == "✔ Test run with 5 tests passed after 1 seconds.")
        let bad = try engine.recordTestOutput(project: project, item: item, output: "✘ Test \"x\" failed\n✘ Test run with 5 tests failed.", exitCode: 1, commit: "abc1234")
        #expect(bad.status == .fail)
        #expect(bad.details == ["✘ Test \"x\" failed", "✘ Test run with 5 tests failed."])
        let text = engine.testEvidenceText(project: project, item: item, head: "abc1234")
        #expect(text.contains("- Test ở abc1234: ✘ Test run with 5 tests failed. (exit 1)"))
        #expect(!text.contains("PHPUnit"))
    }
}
