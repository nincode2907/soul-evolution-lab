import Foundation

/// The test run of a project that is not Soul, read from what its own tool prints: pass or fail by the exit code, and the tool's
/// summary line for the owner and the reviewer. Soul keeps its PHPUnit reader (known failures, new failures).
public enum TestOutput {
    /// Summary lines of common test tools, most specific first.
    static let summaryPatterns = [
        #"Test run with \d+ tests?.*(passed|failed).*"#,              // Swift Testing
        #"Executed \d+ tests?, with \d+ failures?.*"#,                 // XCTest
        #"test result: (ok|FAILED)\. \d+ passed.*"#,                   // cargo
        #"=+ .*\b(passed|failed|errors?)\b.* in [\d.]+s.* =+"#,        // pytest
        #"^Tests:\s+.*\btotal\b.*"#,                                   // jest
        #"^\s*Tests\s+\d+ (passed|failed).*"#,                         // vitest
        #"^\d+ (passing|failing).*"#,                                  // mocha
        #"^(ok|FAIL)\s+\S+.*"#,                                        // go
        #"^(OK|FAILURES!|Tests: \d+).*"#,                              // PHPUnit run as a plain command
    ]

    /// The tool's own summary line (the last one that matches), else the last line it printed.
    public static func summary(_ output: String) -> String {
        let lines = output.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for line in lines.reversed() {
            if summaryPatterns.contains(where: { line.range(of: $0, options: .regularExpression) != nil }) { return String(line.prefix(240)) }
        }
        return String((lines.last ?? "(không in gì)").prefix(240))
    }

    /// Lines that name what failed, for the reviewer (at most 12).
    public static func failures(_ output: String) -> [String] {
        Array(LogLines.errorLines(in: output).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.prefix(12))
    }

    /// Pass or fail. With an exit code that decides; for pasted output (no exit code) the summary line has to say so.
    public static func passed(_ output: String, exitCode: Int32?) -> Bool {
        if let exitCode { return exitCode == 0 }
        let s = summary(output).lowercased()
        let noFailure = s.contains("with 0 failures") || s.contains(" 0 failed")
        if ["fail", "error", "✘"].contains(where: { s.contains($0) }) && !noFailure { return false }
        return s.contains("pass") || s.hasPrefix("ok") || s.hasPrefix("✔") || noFailure
    }
}

public extension RoundConfig {
    /// How a project's test run is named to the owner and the reviewer: “PHPUnit” for Soul, else its own command (“Test (swift test)”).
    static func testLabel(project: Project, command: String) -> String {
        if project.hasEvolutionPlugin { return "PHPUnit" }
        let c = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty else { return "Test" }
        return "Test (\(c.count > 40 ? String(c.prefix(40)) + "…" : c))"
    }
}
