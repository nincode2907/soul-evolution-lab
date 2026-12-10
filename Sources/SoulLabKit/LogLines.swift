import Foundation

/// What a line of a run log is, so the owner can see at a glance which lines are errors, which are the AI's own words
/// and which are the tools it called. Works on the readable log (`WorkerAdapter.readableLog`) and on raw build / test output.
public enum LogKind: Sendable, Equatable {
    case plain
    /// The AI's own words («Claude: …», «Codex: …») and the lines that continue them.
    case ai
    /// A tool the AI called: «→ Read file», «$ swift build», «✎ sửa file».
    case tool
    case step
    case success
    case warning
    case error
    /// The lines under an error that belong to it (the code excerpt and the caret line of a compiler error).
    case errorDetail

    public var isError: Bool { self == .error || self == .errorDetail }
}

public enum LogLines {
    /// One kind per line. A line is judged with its neighbours: what follows an AI message is still the message
    /// (prose may mention «error:» without being one), and what is indented under an error is part of it.
    public static func classify(_ lines: [String]) -> [LogKind] {
        var out: [LogKind] = []
        out.reserveCapacity(lines.count)
        var prose = false
        var detailLeft = 0
        for raw in lines {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("Claude:") || l.hasPrefix("Codex:") {
                prose = true; detailLeft = 0
                out.append(.ai)
                continue
            }
            let marker = l.hasPrefix("→ ") || l.hasPrefix("$ ") || l.hasPrefix("✎") || l.hasPrefix("■") || l.hasPrefix("✗")
            if prose && !marker { out.append(.ai); continue }
            prose = false

            if l.hasPrefix("→ ") || l.hasPrefix("$ ") || l.hasPrefix("✎") {
                detailLeft = 0
                out.append(.tool)
            } else if l.hasPrefix("■") {
                detailLeft = 0
                out.append(l.contains("(lỗi") ? .error : .success)
            } else if isError(l) {
                detailLeft = 15
                out.append(.error)
            } else if detailLeft > 0, isDetail(raw) {
                detailLeft -= 1
                out.append(.errorDetail)
            } else if isWarning(l) {
                detailLeft = 0
                out.append(.warning)
            } else if isSuccess(l) {
                detailLeft = 0
                out.append(.success)
            } else if isStep(l) {
                detailLeft = 0
                out.append(.step)
            } else {
                detailLeft = 0
                out.append(.plain)
            }
        }
        return out
    }

    /// The error lines of a log with the lines under them: what the owner pastes to an AI or a report.
    public static func errorLines(in text: String) -> [String] {
        let lines = text.components(separatedBy: .newlines)
        let kinds = classify(lines)
        return zip(lines, kinds).filter { $0.1.isError }.map { $0.0.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression) }
    }

    static func matches(_ s: String, _ pattern: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }

    static func isError(_ l: String) -> Bool {
        l.hasPrefix("✗") || l.contains("✘") || l.hasPrefix("Lỗi")
            || matches(l, "(?i)(^|[\\s\\]\\)])(fatal error|error|fatal)\\s*:")
            || matches(l, "^error\\[E\\d+\\]:")                      // rustc

            || matches(l, "\\bFAILED\\b")
            || matches(l, "exited with (code |status )?[1-9]")
            || matches(l, "with [1-9][0-9]* failures?")
    }

    static func isWarning(_ l: String) -> Bool {
        l.hasPrefix("⚠") || matches(l, "(?i)(^|[\\s\\]\\)])warning\\s*:")
    }

    static func isSuccess(_ l: String) -> Bool {
        l.hasPrefix("✔") || l.contains("Build complete") || (l.contains(" passed") && !l.contains("failed"))
            || (l.contains("Executed") && l.contains("with 0 failures"))
    }

    static func isStep(_ l: String) -> Bool {
        l.hasPrefix("==>") || l.hasPrefix("Building for") || l.hasPrefix("Test run started")
    }

    /// Indented, or the «12 | code» / «   | ^~~~» shape of a compiler excerpt.
    static func isDetail(_ raw: String) -> Bool {
        guard !raw.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        if raw.first == " " || raw.first == "\t" { return true }
        return matches(raw, "^\\s*[0-9]+ \\|") || raw.hasPrefix("|")
    }

    // MARK: Showing lines

    /// A line cut for display: a tool call can be a whole shell script. Errors are never cut.
    public static func shortened(_ line: String, kind: LogKind, limit: Int = 160) -> String {
        guard kind == .tool, line.count > limit else { return line }
        return String(line.prefix(limit)) + "…"
    }

    /// The AI's words with their markdown shown as formatting: `**bold**`, `code`, links. Line breaks stay as written.
    /// Not markdown that makes sense inline (headings, lists) is left as text, except the `#` of a heading.
    public static func markdown(_ text: String) -> AttributedString {
        let cleaned = text.replacingOccurrences(of: #"(?m)^\s*#{1,6}\s+"#, with: "", options: .regularExpression)
        let options = AttributedString.MarkdownParsingOptions(allowsExtendedAttributes: false,
                                                              interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: cleaned, options: options)) ?? AttributedString(cleaned)
    }
}
