import Foundation

/// A project's `.env` against its `.env.example`, without ever reading out a value of `.env`: the screen says which variables are
/// set, empty or missing, explains each with the comment above it in `.env.example`, and the owner edits `.env` in his own editor.
/// Lingora ran four milestones without `.env`, so `CODEX_SERVER_URL` was empty and its AI never ran (10/12/2026).
public struct EnvFileReport: Equatable, Sendable {
    public enum Status: String, Sendable { case set, empty, missing }

    public struct Variable: Equatable, Sendable, Identifiable {
        public var key: String
        /// The comment lines right above it in `.env.example`.
        public var note: String
        /// Its value in `.env.example` (a template, meant to be read).
        public var suggested: String
        public var status: Status
        /// `.env` holds exactly the suggested value (only said, never shown).
        public var sameAsSuggested: Bool
        /// An environment rule names it, so leaving it empty breaks something the lab knows about.
        public var namedByRule: Bool
        public var id: String { key }
    }

    public var examplePath: String
    public var envPath: String
    public var envExists: Bool
    public var exampleExists: Bool
    public var variables: [Variable]
    /// Keys only in `.env` (names only).
    public var extraKeys: [String]
    /// `.env` is not ignored by git: its secrets could be committed.
    public var envTracked: Bool

    /// Variables that need the owner: one an environment rule names without a value, or one left empty while `.env.example`
    /// suggests a value. A variable `.env` does not mention takes the app's default: shown, not counted (note-os has 16 such).
    public var problems: [Variable] {
        variables.filter { v in
            (v.namedByRule && v.status != .set) || (v.status == .empty && !v.suggested.isEmpty)
        }
    }
}

public enum EnvFile {
    public struct Entry: Equatable, Sendable {
        public var key: String
        public var value: String
        public var note: String
    }

    /// `KEY=value` lines (with `export`, quotes and a trailing ` # comment` handled); the comment block right above a key is its note.
    public static func parse(_ text: String) -> [Entry] {
        var out: [Entry] = []
        var note: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { note = []; continue }
            if line.hasPrefix("#") {
                note.append(line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces))
                continue
            }
            var body = line
            if body.hasPrefix("export ") { body = String(body.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
            guard let eq = body.firstIndex(of: "=") else { note = []; continue }
            let key = body[..<eq].trimmingCharacters(in: .whitespaces)
            guard key.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil else { note = []; continue }
            var value = body[body.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if let q = value.first, q == "\"" || q == "'", value.count >= 2, let end = value.dropFirst().firstIndex(of: q) {
                value = String(value[value.index(after: value.startIndex)..<end])
            } else if let hash = value.range(of: " #") {
                value = value[..<hash.lowerBound].trimmingCharacters(in: .whitespaces)
            }
            out.append(Entry(key: key, value: value, note: note.joined(separator: " ")))
            note = []
        }
        return out
    }

    /// Variable names an environment rule writes in backticks or as `NAME=` (`CODEX_SERVER_URL`).
    public static func keysNamed(by rules: [EnvRule]) -> Set<String> {
        var keys = Set<String>()
        let re = try? NSRegularExpression(pattern: #"\b([A-Z][A-Z0-9]*_[A-Z0-9_]+)\b"#)
        for r in rules where r.status == .active && r.enabled {
            let ns = r.text as NSString
            re?.matches(in: r.text, range: NSRange(location: 0, length: ns.length)).forEach { keys.insert(ns.substring(with: $0.range(at: 1))) }
        }
        return keys
    }

    /// nil when the project has neither file.
    public static func report(repo: String, rules: [EnvRule] = [], tracked: ((String) -> Bool)? = nil) -> EnvFileReport? {
        let example = (repo as NSString).appendingPathComponent(".env.example")
        let env = (repo as NSString).appendingPathComponent(".env")
        let fm = FileManager.default
        let exampleText = try? String(contentsOfFile: example, encoding: .utf8)
        let envText = try? String(contentsOfFile: env, encoding: .utf8)
        guard exampleText != nil || envText != nil else { return nil }
        let suggested = parse(exampleText ?? "")
        var actual: [String: String] = [:]
        for e in parse(envText ?? "") { actual[e.key] = e.value }
        let named = keysNamed(by: rules)
        var seen = Set<String>()
        let variables = suggested.compactMap { s -> EnvFileReport.Variable? in
            guard seen.insert(s.key).inserted else { return nil }
            let v = actual[s.key]
            let status: EnvFileReport.Status = v == nil ? .missing : (v!.isEmpty ? .empty : .set)
            return .init(key: s.key, note: s.note, suggested: s.value, status: status,
                         sameAsSuggested: v != nil && v == s.value, namedByRule: named.contains(s.key))
        }
        let extra = actual.keys.filter { !seen.contains($0) }.sorted()
        return EnvFileReport(examplePath: example, envPath: env, envExists: envText != nil || fm.fileExists(atPath: env),
                             exampleExists: exampleText != nil, variables: variables, extraKeys: extra,
                             envTracked: envText != nil && (tracked?(repo) ?? false))
    }

    /// `.env` is tracked or not ignored by git in this repo.
    public static func envNotIgnored(repo: String) -> Bool {
        guard FileManager.default.fileExists(atPath: (repo as NSString).appendingPathComponent(".git")) else { return false }
        let out = try? ProcessRunner.run(executable: "/usr/bin/git", arguments: ["check-ignore", "-q", ".env"], cwd: repo, timeoutSeconds: 10)
        return out?.exitCode == 1
    }

    /// «Tạo .env»: a copy of `.env.example`, never over an existing `.env`.
    public static func createFromExample(repo: String) throws {
        let example = (repo as NSString).appendingPathComponent(".env.example")
        let env = (repo as NSString).appendingPathComponent(".env")
        guard !FileManager.default.fileExists(atPath: env) else { return }
        try FileManager.default.copyItem(atPath: example, toPath: env)
    }
}
