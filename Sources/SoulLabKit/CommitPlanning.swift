import Foundation

/// A commit message as the owner edits it: a one-line subject and a free body, joined by a blank line.
public struct CommitMessage: Equatable, Sendable {
    public var subject: String
    public var body: String

    public static let subjectLimit = 72

    public init(subject: String = "", body: String = "") { self.subject = subject; self.body = body }

    public init(raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let first = text.components(separatedBy: "\n").first ?? ""
        subject = first.trimmingCharacters(in: .whitespaces)
        body = String(text.dropFirst(first.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var raw: String {
        let s = subject.trimmingCharacters(in: .whitespaces)
        let b = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return b.isEmpty ? s : s + "\n\n" + b
    }

    public var subjectTooLong: Bool { subject.count > Self.subjectLimit }
    public var isEmpty: Bool { subject.trimmingCharacters(in: .whitespaces).isEmpty }
}

/// Reading what a set of uncommitted changes looks like: sizes, and commits that lean on each other.
public enum CommitPlanning {
    public struct Stat: Equatable, Sendable {
        public var added: Int
        public var removed: Int
        public init(added: Int, removed: Int) { self.added = added; self.removed = removed }
    }

    /// `git diff --numstat --no-renames` → path: lines added / removed. Binary files («-  -») count as zero.
    public static func parseNumstat(_ out: String) -> [String: Stat] {
        var result: [String: Stat] = [:]
        for line in out.components(separatedBy: .newlines) {
            let parts = line.components(separatedBy: "\t")
            guard parts.count >= 3 else { continue }
            result[parts[2...].joined(separator: "\t")] = Stat(added: Int(parts[0]) ?? 0, removed: Int(parts[1]) ?? 0)
        }
        return result
    }

    /// Lines of a new (untracked) file, the way `git diff` would count them: every line is an addition.
    public static func lineCount(of text: String) -> Int {
        if text.isEmpty { return 0 }
        let n = text.components(separatedBy: "\n").count
        return text.hasSuffix("\n") ? n - 1 : n
    }

    /// Names of the top-level types a Swift source declares (`struct Foo`, `final class Bar`, `enum`, `protocol`, `actor`).
    /// Nested types are left out: other files reach them through the outer type, and names like `Result` would match everything.
    public static func declaredTypes(in source: String) -> Set<String> {
        var names = Set<String>()
        let pattern = #"(?m)^(?:@\w+\s+)*(?:(?:public|internal|private|fileprivate|open|final|indirect)\s+)*(?:struct|class|enum|protocol|actor)\s+([A-Z][A-Za-z0-9_]{2,})"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return names }
        let ns = source as NSString
        for m in re.matches(in: source, range: NSRange(location: 0, length: ns.length)) where m.numberOfRanges > 1 {
            names.insert(ns.substring(with: m.range(at: 1)))
        }
        return names
    }

    /// Identifiers used in a source (word tokens), to ask «does this file mention that type?» without a regex per name.
    static func identifiers(in source: String) -> Set<String> {
        var tokens = Set<String>()
        var current = ""
        // Comments and string literals mention names without using them.
        let code = source
            .replacingOccurrences(of: #""(?:[^"\\\n]|\\.)*""#, with: "\"\"", options: .regularExpression)
            .replacingOccurrences(of: #"//[^\n]*"#, with: "", options: .regularExpression)
        for ch in code.unicodeScalars {
            if CharacterSet.alphanumerics.contains(ch) || ch == "_" { current.unicodeScalars.append(ch) } else {
                if current.count >= 3 { tokens.insert(current) }
                current = ""
            }
        }
        if current.count >= 3 { tokens.insert(current) }
        return tokens
    }

    /// Commits that would not build alone: a Swift file in one commit uses a type that only a NEW file of another waiting commit
    /// declares. Returns, per commit id, what it leans on («dùng `LogLines` khai báo ở commit 2»).
    public static func dependencies(groups: [(id: String, files: [String])], newFiles: Set<String>,
                                    read: (String) -> String?) -> [String: [String]] {
        var declared: [String: Int] = [:]   // type name → index of the commit that adds it
        for (i, g) in groups.enumerated() {
            for f in g.files where newFiles.contains(f) && f.hasSuffix(".swift") {
                if let src = read(f) { for name in declaredTypes(in: src) where declared[name] == nil { declared[name] = i } }
            }
        }
        guard !declared.isEmpty else { return [:] }
        var out: [String: [String]] = [:]
        for (i, g) in groups.enumerated() {
            var notes: [String] = []
            for f in g.files where f.hasSuffix(".swift") {
                guard let src = read(f) else { continue }
                let own = declaredTypes(in: src)
                let used = identifiers(in: src)
                for (name, home) in declared where home != i && !own.contains(name) && used.contains(name) {
                    let note = "dùng `\(name)` khai báo ở commit \(home + 1)"
                    if !notes.contains(note) { notes.append(note) }
                }
            }
            if !notes.isEmpty { out[g.id] = Array(notes.sorted().prefix(3)) }
        }
        return out
    }
}

/// The git calls behind «Push» and «Hoàn tác commit» in the commit panel. Each is one explicit owner action.
public enum CommitGit {
    static func run(_ args: [String], repo: String, timeout: Double = 30) -> CommandOutput? {
        guard let bin = GitInspector.gitBinary() else { return nil }
        // ProcessRunner hides the global git config; push needs the owner's credentials helper.
        var env = ["GIT_TERMINAL_PROMPT": "0"]
        let cfg = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gitconfig").path
        if FileManager.default.fileExists(atPath: cfg) { env["GIT_CONFIG_GLOBAL"] = cfg }
        return try? ProcessRunner.run(executable: bin, arguments: ["-C", repo] + args, extraEnv: env, timeoutSeconds: timeout)
    }

    static func text(_ out: CommandOutput?) -> String {
        guard let out else { return "" }
        return (out.stderr.isEmpty ? out.stdout : out.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Commits the current branch has that its upstream does not (local knowledge, no network). Nil without an upstream.
    public static func ahead(repo: String) -> Int? {
        guard let out = run(["rev-list", "--count", "@{u}..HEAD"], repo: repo), out.exitCode == 0 else { return nil }
        return Int(out.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// «branch → remote/branch» for the confirmation text. Nil without an upstream.
    public static func upstreamDescription(repo: String) -> String? {
        guard let b = run(["branch", "--show-current"], repo: repo), b.exitCode == 0,
              let u = run(["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}"], repo: repo), u.exitCode == 0 else { return nil }
        let branch = b.stdout.trimmingCharacters(in: .whitespacesAndNewlines), up = u.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return branch.isEmpty || up.isEmpty ? nil : "\(branch) → \(up)"
    }

    /// The remote the current branch pushes to (`origin`).
    public static func remoteName(repo: String) -> String? {
        guard let b = run(["branch", "--show-current"], repo: repo), b.exitCode == 0 else { return nil }
        let branch = b.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !branch.isEmpty, let r = run(["config", "--get", "branch.\(branch).remote"], repo: repo), r.exitCode == 0 else { return nil }
        let name = r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// `git push` of the current branch to its upstream (no force, no new branch), then each given tag by name.
    public static func push(repo: String, tags: [String] = []) -> (ok: Bool, message: String) {
        guard upstreamDescription(repo: repo) != nil else { return (false, "Nhánh hiện tại chưa có remote để push.") }
        let out = run(["push"], repo: repo, timeout: 180)
        guard out?.exitCode == 0 else { return (false, text(out)) }
        var message = text(out).isEmpty ? "Đã push." : text(out)
        if !tags.isEmpty, let remote = remoteName(repo: repo) {
            for t in tags {
                let r = run(["push", remote, "refs/tags/\(t)"], repo: repo, timeout: 120)
                if r?.exitCode != 0 { return (false, "Đã push nhánh, nhưng tag \(t) lỗi: \(text(r))") }
            }
            message += " Tag: " + tags.joined(separator: ", ") + "."
        }
        return (true, message)
    }

    // MARK: Tags

    public static func tagExists(repo: String, name: String) -> Bool {
        run(["rev-parse", "-q", "--verify", "refs/tags/\(name)"], repo: repo)?.exitCode == 0
    }

    /// An annotated tag on HEAD. Refuses a name already in use.
    public static func createTag(repo: String, name: String, message: String) -> (ok: Bool, message: String) {
        guard !tagExists(repo: repo, name: name) else { return (false, "Tag \(name) đã có.") }
        let out = run(["-c", "user.name=My Lab", "-c", "user.email=lab@localhost", "tag", "-a", name, "-m", message], repo: repo)
        return (out?.exitCode == 0, text(out))
    }

    public static func deleteTag(repo: String, name: String) {
        _ = run(["tag", "-d", name], repo: repo)
    }

    /// Version tags that exist here but not on the remote. Asks the remote (network, a second or two): call it off the main thread
    /// and only when the owner looks at push. Empty when the remote cannot be reached.
    public static func unpushedVersionTags(repo: String) -> [String] {
        guard let remote = remoteName(repo: repo),
              let local = run(["tag", "--list"], repo: repo), local.exitCode == 0,
              let far = run(["ls-remote", "--tags", "--refs", remote], repo: repo, timeout: 25), far.exitCode == 0 else { return [] }
        let onRemote = Set(far.stdout.components(separatedBy: .newlines).compactMap { $0.components(separatedBy: "refs/tags/").last }
            .map { $0.trimmingCharacters(in: .whitespaces) })
        return local.stdout.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && ProjectVersion.parse($0) != nil && !onRemote.contains($0) }
    }

    /// Takes the last commit back and keeps its files as changes (`git reset HEAD~1`, working tree untouched). Only when HEAD is
    /// still `expectedShort` and the commit is not in the upstream.
    public static func undoLast(repo: String, expectedShort: String) -> (ok: Bool, message: String) {
        guard let head = run(["rev-parse", "--short", "HEAD"], repo: repo), head.exitCode == 0,
              head.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == expectedShort else {
            return (false, "Commit \(expectedShort) không còn là commit mới nhất, không hoàn tác được từ đây.")
        }
        if let up = run(["merge-base", "--is-ancestor", "HEAD", "@{u}"], repo: repo), up.exitCode == 0 {
            return (false, "Commit \(expectedShort) đã nằm trên remote, không hoàn tác được từ đây.")
        }
        guard let parent = run(["rev-parse", "--verify", "-q", "HEAD~1"], repo: repo), parent.exitCode == 0 else {
            return (false, "Đây là commit đầu tiên của repo, không hoàn tác được từ đây.")
        }
        let out = run(["reset", "-q", "HEAD~1"], repo: repo)
        return (out?.exitCode == 0, text(out))
    }
}
