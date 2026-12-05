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
