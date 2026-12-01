import Foundation

// MARK: - PHPUnit output

public struct PhpUnitReport: Equatable, Sendable {
    public var tests: Int?
    /// `Class::method` of every failed or errored test (data-set suffix removed).
    public var failed: [String]
    public var summary: String
    /// PHPUnit reached its summary line. False for a crash, a memory exhaustion or a cut-off run: the result is unknown, not green.
    public var finished: Bool
}

public enum PhpUnitOutputParser {
    static func stripANSI(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
    }

    /// Reads PHPUnit 12 output (`There were N failures:` / `errors:` sections, `Tests: …` or `OK (…)` summary).
    public static func parse(_ raw: String) -> PhpUnitReport {
        let text = stripANSI(raw)
        var failed: [String] = []
        var inSection = false
        for line in text.components(separatedBy: .newlines) {
            if line.range(of: #"^There (was|were) \d+ (failure|error)s?:"#, options: .regularExpression) != nil {
                inSection = true
                continue
            }
            if line.range(of: #"^There (was|were) \d+ (warning|risky test|skipped test|deprecation|notice|incomplete test|PHPUnit)"#, options: .regularExpression) != nil
                || line.hasPrefix("FAILURES!") || line.hasPrefix("ERRORS!") || line.hasPrefix("OK") || line.hasPrefix("WARNINGS!") {
                inSection = false
                continue
            }
            guard inSection, let r = line.range(of: #"^\d+\) (\S+::\S+)"#, options: .regularExpression) else { continue }
            let name = String(line[r]).replacingOccurrences(of: #"^\d+\) "#, with: "", options: .regularExpression)
            if !failed.contains(name) { failed.append(name) }
        }

        var tests: Int?
        var summary = ""
        var finished = false
        for line in text.components(separatedBy: .newlines).reversed() {
            if line.hasPrefix("Tests:") {
                summary = line.trimmingCharacters(in: .whitespaces)
                tests = firstInt(after: "Tests:", in: line)
                finished = true
                break
            }
            if line.hasPrefix("OK (") {
                summary = line.trimmingCharacters(in: .whitespaces)
                tests = firstInt(after: "OK (", in: line)
                finished = true
                break
            }
        }
        return PhpUnitReport(tests: tests, failed: failed, summary: summary, finished: finished)
    }

    private static func firstInt(after marker: String, in line: String) -> Int? {
        guard let r = line.range(of: marker) else { return nil }
        let digits = line[r.upperBound...].drop { !$0.isNumber }.prefix { $0.isNumber }
        return Int(digits)
    }
}

// MARK: - Known failures

public struct KnownFailureList: Equatable, Sendable {
    /// Failures the project already has (matched by class name or `Class::method`).
    public var known: [String]
    /// Tests the project runs with `--exclude-filter` (not failures; reported, never counted).
    public var excluded: [String]

    public init(known: [String] = [], excluded: [String] = []) {
        self.known = known
        self.excluded = excluded
    }

    /// Reads the sentence of `state.md` that starts «Lỗi test có sẵn»: every backticked `Class` or `Class::method` is a known failure,
    /// except the one named in the `--exclude-filter` of the same sentence.
    public static func parse(stateMarkdown: String) -> KnownFailureList {
        guard let line = stateMarkdown.components(separatedBy: .newlines).first(where: { $0.contains("Lỗi test có sẵn") }) else { return KnownFailureList() }
        var spans: [String] = []
        var rest = Substring(line)
        while let open = rest.firstIndex(of: "`") {
            let after = rest.index(after: open)
            guard let close = rest[after...].firstIndex(of: "`") else { break }
            spans.append(String(rest[after..<close]))
            rest = rest[rest.index(after: close)...]
        }
        var excluded: [String] = []
        for s in spans where s == "--exclude-filter" || s.hasPrefix("--exclude-filter ") {
            excluded.append(s.replacingOccurrences(of: "--exclude-filter", with: "").trimmingCharacters(in: .whitespaces))
        }
        let excludedMethods = Set(excluded.filter { !$0.isEmpty })
        var known: [String] = []
        for s in spans where s.range(of: #"^[A-Za-z0-9_\\]+(::[A-Za-z0-9_]+)?$"#, options: .regularExpression) != nil {
            let isTestName = s.hasSuffix("Test") || s.contains("Test::")
            let method = s.components(separatedBy: "::").last ?? s
            if isTestName, !excludedMethods.contains(method), !known.contains(s) { known.append(s) }
        }
        return KnownFailureList(known: known, excluded: Array(excludedMethods).sorted())
    }

    /// True when a failed `Namespace\Class::method` is on the list.
    public func covers(_ failed: String) -> Bool {
        let cls = (failed.components(separatedBy: "::").first ?? failed).components(separatedBy: "\\").last ?? failed
        let method = failed.components(separatedBy: "::").dropFirst().first ?? ""
        return known.contains { k in
            let parts = k.components(separatedBy: "::")
            let kc = parts[0].components(separatedBy: "\\").last ?? parts[0]
            if parts.count == 1 { return kc == cls }
            return kc == cls && parts[1] == method
        }
    }

    public func unexpected(in report: PhpUnitReport) -> [String] {
        report.failed.filter { !covers($0) }
    }
}

// MARK: - Q29 keyword-regex ratchet

/// A port of `tests/Feature/KeywordRegexRatchetTest.php`: the number of keyword-list regex lines per file under `app/` may only go down.
/// Counting here (not by running the PHP test) keeps it free of Docker and models; the port is checked against the real baseline file in the tests.
public enum KeywordRatchet {
    static let pattern = #"\((?:\?:|\?<[!=]|\?[!=])?[a-z][a-z ]{1,}(?:\|[a-z][a-z ?]{1,}){3,}"#

    public static func counts(appDir: String) -> [String: Int] {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let walker = FileManager.default.enumerator(atPath: appDir) else { return [:] }
        var out: [String: Int] = [:]
        for case let rel as String in walker where rel.hasSuffix(".php") {
            let full = (appDir as NSString).appendingPathComponent(rel)
            guard let text = (try? String(contentsOfFile: full, encoding: .utf8)) ?? (try? String(contentsOfFile: full, encoding: .isoLatin1)) else { continue }
            var n = 0
            text.enumerateLines { line, _ in
                guard line.contains("'") || line.contains("\"") else { return }
                if regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil { n += 1 }
            }
            if n > 0 { out[rel] = n }
        }
        return out
    }

    public static func baseline(json: Data) -> [String: Int]? {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let files = root["files"] as? [String: Any] else { return nil }
        var out: [String: Int] = [:]
        for (k, v) in files { out[k] = v as? Int ?? Int("\(v)") ?? 0 }
        return out
    }

    public struct Comparison: Equatable, Sendable {
        public let grew: [String]
        public let shrank: [String]
        public let baselineTotal: Int
        public let nowTotal: Int
        public var passed: Bool { grew.isEmpty }
    }

    public static func compare(baseline: [String: Int], now: [String: Int]) -> Comparison {
        var grew: [String] = []
        var shrank: [String] = []
        for (file, n) in now.sorted(by: { $0.key < $1.key }) where n > (baseline[file] ?? 0) {
            grew.append("\(file): \(baseline[file] ?? 0) → \(n)")
        }
        for (file, n) in baseline.sorted(by: { $0.key < $1.key }) where (now[file] ?? 0) < n {
            shrank.append("\(file): \(n) → \(now[file] ?? 0)")
        }
        return Comparison(grew: grew, shrank: shrank, baselineTotal: baseline.values.reduce(0, +), nowTotal: now.values.reduce(0, +))
    }
}

// MARK: - Prompt size (optional guard)

/// Optional guard of 21/11 (not decided by the owner): the size of each prompt section may only go down, like the regex ratchet.
/// The lab has no tool that measures sections yet, so it compares two stored `{section: characters}` maps and shows the fact it already has:
/// PromptComposerTest fails today (6295 characters against a cap of 4560).
public enum PromptSizeRatchet {
    public struct Comparison: Equatable, Sendable {
        public let grew: [String]
        public var passed: Bool { grew.isEmpty }
    }

    public static func compare(base: [String: Int], now: [String: Int]) -> Comparison {
        Comparison(grew: now.sorted { $0.key < $1.key }.filter { $0.value > (base[$0.key] ?? 0) }.map { "\($0.key): \(base[$0.key] ?? 0) → \($0.value)" })
    }

    public static func parse(json: String) -> [String: Int]? {
        guard let d = json.data(using: .utf8), let m = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        var out: [String: Int] = [:]
        for (k, v) in m { if let n = v as? Int { out[k] = n } }
        return out.isEmpty ? nil : out
    }
}
