import Testing
@testable import SoulLabKit

@Suite("Log: loại từng dòng")
struct LogLinesTests {
    @Test func buildOutputIsSortedByKind() {
        let lines = [
            "Building for debugging...",
            "[3/9] Compiling Foo.swift",
            "/src/Foo.swift:12:5: error: cannot find 'x' in scope",
            "10 |     let a = 1",
            "11 |     use(x)",
            "   |         `- error: cannot find 'x' in scope",
            "/src/Bar.swift:3:1: warning: unused variable",
            "Build complete! (9.75s)",
        ]
        #expect(LogLines.classify(lines) == [.step, .plain, .error, .errorDetail, .errorDetail, .error, .warning, .success])
    }

    @Test func aiProseMentioningErrorIsNotAnError() {
        let lines = [
            "Claude: Tôi đọc file.",
            "Lỗi nằm ở error: dòng 5 của log",
            "→ Read Foo.swift",
            "$ swift build",
            "src/Foo.swift:1:1: error: boom",
            "✎ sửa file",
            "■ Xong (ok · $0.12)",
        ]
        #expect(LogLines.classify(lines) == [.ai, .ai, .tool, .tool, .error, .tool, .success])
        #expect(LogLines.classify(["■ Xong (lỗi)"]) == [.error])
    }

    @Test func testRunLines() {
        let lines = [
            "✘ Test \"x\" failed after 0.1 seconds",
            "✔ Test \"y\" passed after 0.2 seconds",
            "Test run with 145 tests passed after 9.1 seconds.",
            "Executed 3 tests, with 1 failures (0 unexpected)",
            "0 failures",
        ]
        #expect(LogLines.classify(lines) == [.error, .success, .success, .error, .plain])
    }

    @Test func errorLinesKeepTheExcerptButNothingElse() {
        let text = "Compiling\nFoo.swift:1:1: error: boom\n  let x = y   \n  ^\nBuild complete!\nfatal: no repo\n"
        #expect(LogLines.errorLines(in: text) == ["Foo.swift:1:1: error: boom", "  let x = y", "  ^", "fatal: no repo"])
        #expect(LogLines.errorLines(in: "all good").isEmpty)
    }

    @Test func longToolLinesAreCutButErrorsAreNot() {
        let long = "→ Bash " + String(repeating: "x", count: 300)
        #expect(LogLines.shortened(long, kind: .tool).count == 161)
        #expect(LogLines.shortened(long, kind: .tool).hasSuffix("…"))
        #expect(LogLines.shortened("→ Read a.swift", kind: .tool) == "→ Read a.swift")
        #expect(LogLines.shortened(long, kind: .error) == long)
    }

    @Test func aiMarkdownBecomesFormatting() {
        let a = LogLines.markdown("- **Cờ:** mã nằm sau `\"t6\"`, tắt cờ là về nút cũ.\n## Tiêu đề")
        let plain = String(a.characters)
        #expect(!plain.contains("**"))
        #expect(!plain.contains("`"))
        #expect(plain.contains("Cờ: mã nằm sau"))
        #expect(plain.contains("\n"))
        #expect(!plain.contains("##"))
        #expect(a.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
        #expect(a.runs.contains { $0.inlinePresentationIntent?.contains(.code) == true })
        // A lone asterisk or a path stays as written.
        #expect(String(LogLines.markdown("a * b and src/*.swift").characters).contains("src/*.swift"))
    }
}
