import Foundation

/// The version of a project as its repo states it, and what raising it means: «v1.8 → v1.9», «1.0.0 → 1.0.1», «v1.0 → v2.0».
/// The shape is kept: two numbers stay two (a patch bump adds the third), a «v» prefix stays.
public struct ProjectVersion: Equatable, Sendable {
    /// Where the current version was read from; also where a new one is written.
    public enum Source: Equatable, Sendable {
        /// A git tag (`v1.8`): a new version becomes a new tag on the last commit.
        case tag(String)
        /// A file (`VERSION`, `package.json`, `pyproject.toml`): the file is edited in the last commit.
        case file(String)
        /// The subject of a commit that starts with the version («v1.8: …»): the last commit's subject gets the new prefix.
        case commitSubject(String)
    }

    public enum Bump: String, Codable, CaseIterable, Sendable {
        case none, patch, minor, major
        public var label: String {
            switch self {
            case .none: return "Giữ nguyên"
            case .patch: return "Patch"
            case .minor: return "Minor"
            case .major: return "Major"
            }
        }
        /// What the owner reads: «sửa lỗi nhỏ», «thêm tính năng», «đổi lớn».
        public var meaning: String {
            switch self {
            case .none: return "không đổi phiên bản"
            case .patch: return "sửa lỗi, chỉnh nhỏ"
            case .minor: return "thêm tính năng, tương thích cũ"
            case .major: return "đổi lớn, có thể không tương thích"
            }
        }
    }

    /// How a new version is written down. The repo's own way is the default; a tag works in any repo and keeps small bumps
    /// out of the commit history.
    public enum WriteMode: String, CaseIterable, Codable, Sendable {
        case tag, commitSubject, file
        public var label: String {
            switch self {
            case .tag: return "Tag git"
            case .commitSubject: return "Tiêu đề commit"
            case .file: return "File phiên bản"
            }
        }
    }

    public var numbers: [Int]
    public var prefix: String
    public var source: Source

    /// The way this repo states its version.
    public var nativeMode: WriteMode {
        switch source {
        case .tag: return .tag
        case .commitSubject: return .commitSubject
        case .file: return .file
        }
    }

    /// The ways a new version can be written here: a tag and the commit subject always; the file only when the version lives in one.
    public var modes: [WriteMode] {
        if case .file = source { return [.file, .tag, .commitSubject] }
        return [.tag, .commitSubject]
    }

    /// The same version, to be written another way.
    public func writing(as mode: WriteMode) -> ProjectVersion {
        var v = self
        switch mode {
        case .tag: v.source = .tag(text)
        case .commitSubject: v.source = .commitSubject("")
        case .file: if case .file = source {} else { v.source = .tag(text) }   // no file to edit: fall back to a tag
        }
        return v
    }

    public init(numbers: [Int], prefix: String = "", source: Source) {
        self.numbers = numbers; self.prefix = prefix; self.source = source
    }

    public var text: String { Self.format(numbers, prefix: prefix) }

    static func format(_ numbers: [Int], prefix: String) -> String { prefix + numbers.map(String.init).joined(separator: ".") }

    /// `v1.8`, `1.0.0`, `V2.1` → (prefix, numbers). Nil when it is not a version.
    public static func parse(_ raw: String) -> (prefix: String, numbers: [Int])? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let re = try? NSRegularExpression(pattern: #"^([vV]?)(\d+)(?:\.(\d+))?(?:\.(\d+))?$"#),
              let m = re.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) else { return nil }
        let ns = s as NSString
        var nums: [Int] = []
        for i in 2...4 where m.range(at: i).location != NSNotFound { nums.append(Int(ns.substring(with: m.range(at: i))) ?? 0) }
        guard nums.count >= 2 else { return nil }   // “7” alone is a number, not a version
        return (ns.substring(with: m.range(at: 1)), nums)
    }

    /// The version after `bump`; nil for `.none`.
    public func next(_ bump: Bump) -> ProjectVersion? {
        var n = numbers
        switch bump {
        case .none: return nil
        case .patch:
            if n.count < 3 { n.append(1) } else { n[2] += 1 }
        case .minor:
            n[1] += 1
            if n.count > 2 { n[2] = 0 }
        case .major:
            n[0] += 1
            n[1] = 0
            if n.count > 2 { n[2] = 0 }
        }
        return ProjectVersion(numbers: n, prefix: prefix, source: source)
    }

    public func nextText(_ bump: Bump) -> String? { next(bump)?.text }

    // MARK: Writing a new version

    /// One sentence for the owner: what raising the version does to the commit. `which` names the commit («commit cuối», «commit này»).
    public func effect(of bump: Bump, subject: String, which: String = "commit cuối") -> String {
        guard let next = nextText(bump) else { return "" }
        switch source {
        case .commitSubject:
            return "Tiêu đề \(which) thành “\(Self.subject(subject.isEmpty ? "…" : subject, with: next))”."
        case .file(let name):
            return "Sửa \(name): \(text) → \(next) trong \(which)."
        case .tag:
            return "Gắn tag \(next) lên \(which). Tag chỉ nằm trên máy cho tới khi sếp bấm Push (sẽ hỏi kèm tag)."
        }
    }

    /// «v1.9: Add parser» from «Add parser» or from «v1.8: Add parser» (an older prefix is replaced).
    public static func subject(_ subject: String, with versionText: String) -> String {
        let stripped = subject.replacingOccurrences(of: #"^[vV]?\d+\.\d+(?:\.\d+)?\s*[:\-–—]\s*"#, with: "", options: .regularExpression)
        return "\(versionText): \(stripped.trimmingCharacters(in: .whitespaces))"
    }

    /// The file's content with the version replaced; nil when the file does not hold `old` where expected.
    public static func replacing(old: String, with new: String, inFile name: String, content: String) -> String? {
        let base = (name as NSString).lastPathComponent
        let esc = NSRegularExpression.escapedPattern(for: old)
        let pattern: String
        switch base {
        case "VERSION": return content.trimmingCharacters(in: .whitespacesAndNewlines) == old
            ? content.replacingOccurrences(of: old, with: new) : nil
        case "package.json": pattern = "(\"version\"\\s*:\\s*\")" + esc + "(\")"
        case "pyproject.toml", "Cargo.toml": pattern = "(?m)^(version\\s*=\\s*\")" + esc + "(\")"
        default: return nil
        }
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: content, range: NSRange(location: 0, length: (content as NSString).length)) else { return nil }
        // Only the first match: a lock file or a dependency may hold the same number again.
        let replacement = re.replacementString(for: m, in: content, offset: 0, template: "$1" + new + "$2")
        return (content as NSString).replacingCharacters(in: m.range, with: replacement)
    }

    // MARK: Reading the current version

    /// The project's version: the newest version tag, else a version file, else the newest commit that starts with one.
    public static func detect(repo: String) -> ProjectVersion? {
        if let tags = run(["tag", "--list", "--sort=-v:refname"], repo: repo)?.stdout {
            for t in tags.components(separatedBy: .newlines) {
                if let p = parse(t) { return ProjectVersion(numbers: p.numbers, prefix: p.prefix, source: .tag(t.trimmingCharacters(in: .whitespaces))) }
            }
        }
        let fm = FileManager.default
        for name in ["VERSION", "package.json", "pyproject.toml", "Cargo.toml"] {
            let path = (repo as NSString).appendingPathComponent(name)
            guard fm.fileExists(atPath: path), let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            if let v = versionInFile(name: name, content: text), let p = parse(v) {
                return ProjectVersion(numbers: p.numbers, prefix: p.prefix, source: .file(name))
            }
        }
        if let log = run(["log", "-n", "300", "--format=%h%x09%s"], repo: repo)?.stdout {
            for line in log.components(separatedBy: .newlines) {
                let parts = line.components(separatedBy: "\t")
                guard parts.count >= 2, let r = parts[1].range(of: #"^[vV]?\d+\.\d+(?:\.\d+)?(?=\s*[:\-–—\s])"#, options: .regularExpression),
                      let p = parse(String(parts[1][r])) else { continue }
                return ProjectVersion(numbers: p.numbers, prefix: p.prefix, source: .commitSubject(parts[0]))
            }
        }
        return nil
    }

    static func versionInFile(name: String, content: String) -> String? {
        let pattern: String
        switch (name as NSString).lastPathComponent {
        case "VERSION": return content.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines).first
        case "package.json": pattern = #""version"\s*:\s*"([^"]+)""#
        default: pattern = #"(?m)^version\s*=\s*"([^"]+)""#
        }
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: content, range: NSRange(location: 0, length: (content as NSString).length)), m.numberOfRanges > 1 else { return nil }
        return (content as NSString).substring(with: m.range(at: 1))
    }

    static func run(_ args: [String], repo: String) -> CommandOutput? {
        guard let bin = GitInspector.gitBinary() else { return nil }
        return try? ProcessRunner.run(executable: bin, arguments: ["-C", repo] + args, timeoutSeconds: 15)
    }
}

/// What the model proposes about a set of changes: the commit text and whether to raise the version.
public struct CommitProposal: Equatable, Sendable {
    public var subject: String
    public var body: String
    public var bump: ProjectVersion.Bump
    public var reason: String

    public init(subject: String, body: String = "", bump: ProjectVersion.Bump = .none, reason: String = "") {
        self.subject = subject; self.body = body; self.bump = bump; self.reason = reason
    }

    /// The version question put to the model, shared by «AI chuẩn bị commit» and «Sửa My Lab».
    public static func versionPrompt(_ v: ProjectVersion?) -> String {
        guard let v else { return "The project has no version yet: answer \"bump\":\"none\"." }
        let how: String
        switch v.source {
        case .tag: how = "a git tag"
        case .file(let f): how = "the file \(f)"
        case .commitSubject(let h): how = "the subject of commit \(h)"
        }
        return """
        The project's current version is \(v.text) (read from \(how)). Decide whether these changes should raise it:
        "none" (internal, refactor or docs only), "patch" (fixes and small tweaks → \(v.nextText(.patch) ?? "")), "minor" (new features that keep what exists working → \(v.nextText(.minor) ?? "")), "major" (a redesign or a break with what exists → \(v.nextText(.major) ?? "")).
        Prefer the smaller bump when unsure. Give "reason" as one short sentence in Vietnamese.
        """
    }

    /// A proposal with a single commit: `{"subject":…,"body":…,"version":{"bump":…,"reason":…}}`.
    public static func parse(_ text: String) -> CommitProposal? {
        guard let obj = jsonObject(in: text), let subject = (obj["subject"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !subject.isEmpty else { return nil }
        let v = version(from: obj)
        return CommitProposal(subject: subject.components(separatedBy: "\n").first ?? subject,
                              body: (obj["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines), bump: v.bump, reason: v.reason)
    }

    /// The `"version"` block of any answer (the commit split has it next to its commit list). `.none` when missing or unreadable.
    public static func version(from text: String) -> (bump: ProjectVersion.Bump, reason: String) {
        guard let obj = jsonObject(in: text) else { return (.none, "") }
        return version(from: obj)
    }

    static func version(from obj: [String: Any]) -> (bump: ProjectVersion.Bump, reason: String) {
        guard let v = obj["version"] as? [String: Any] else { return (.none, "") }
        let bump = ProjectVersion.Bump(rawValue: (v["bump"] as? String ?? "none").lowercased()) ?? .none
        return (bump, (v["reason"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func jsonObject(in text: String) -> [String: Any]? {
        guard let s = text.firstIndex(of: "{"), let e = text.lastIndex(of: "}"), s < e,
              let data = String(text[s...e]).data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    public static func prompt(projectName: String, what: String, files: [String], diff: String, recentSubjects: [String],
                              version: ProjectVersion?) -> String {
        let shape = #"{"subject":"one line, at most 72 characters","body":"why, short, may be empty","version":{"bump":"none|patch|minor|major","reason":"một câu ngắn"}}"#
        return """
        You are writing ONE git commit for the project "\(projectName)". Do NOT run commands and do NOT edit anything: you may only read files.

        What the change is: \(what)

        Files in the commit:
        \(files.map { "- \($0)" }.joined(separator: "\n"))

        Diff (cut at 20000 characters):
        \(diff.isEmpty ? "(none)" : String(diff.prefix(20000)))

        Recent commit subjects of this repo (match their language and style; do not add a version prefix yourself):
        \(recentSubjects.isEmpty ? "(none)" : recentSubjects.joined(separator: "\n"))

        \(versionPrompt(version))

        Answer with ONLY this JSON, nothing before or after it:
        \(shape)
        """
    }
}
