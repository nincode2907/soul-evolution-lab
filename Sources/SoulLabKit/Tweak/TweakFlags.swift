import Foundation

/// On/off switches of changes made through «Sửa My Lab». New code reads `TweakFlags.pick("t12", new, old)` or
/// `if TweakFlags.on("t12") { … } else { … }`: the owner turns one change off without a rebuild or a revert.
/// A flag nobody switched is on. Stored in `<lab root>/tweaks/flags.json`.
public enum TweakFlags {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: Bool]?
    nonisolated(unsafe) private static var fileURL: URL = TweakStore(paths: LabPaths()).flagsURL

    /// Tests point the flags at their own file.
    public static func use(fileURL url: URL) {
        lock.lock(); defer { lock.unlock() }
        fileURL = url
        cache = nil
    }

    public static func on(_ id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if cache == nil { cache = read() }
        return cache?[id] ?? true
    }

    public static func pick<T>(_ id: String, _ new: T, _ old: T) -> T { on(id) ? new : old }

    public static func set(_ id: String, _ value: Bool) {
        lock.lock(); defer { lock.unlock() }
        var all = cache ?? read()
        all[id] = value
        cache = all
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(all) { try? data.write(to: fileURL, options: .atomic) }
    }

    public static func all() -> [String: Bool] {
        lock.lock(); defer { lock.unlock() }
        if cache == nil { cache = read() }
        return cache ?? [:]
    }

    private static func read() -> [String: Bool] {
        guard let data = try? Data(contentsOf: fileURL) else { return [:] }
        return (try? JSONDecoder().decode([String: Bool].self, from: data)) ?? [:]
    }

    /// The flag ids a piece of source code reads.
    public static func ids(in source: String) -> [String] {
        let pattern = #"TweakFlags\.(?:on|pick)\(\s*"(t[0-9]+)""#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = source as NSString
        var out: [String] = []
        for m in re.matches(in: source, range: NSRange(location: 0, length: ns.length)) {
            let id = ns.substring(with: m.range(at: 1))
            if !out.contains(id) { out.append(id) }
        }
        return out
    }

    /// Where the code under `<repo>/Sources` still reads a flag: id → «path:line», comments left out.
    public static func usages(inRepo repo: String) -> [String: [String]] {
        let root = URL(fileURLWithPath: repo).appendingPathComponent("Sources").resolvingSymlinksInPath()
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [:] }
        var out: [String: [String]] = [:]
        for case let url as URL in walker where url.pathExtension == "swift" {
            guard let text = try? String(contentsOf: url, encoding: .utf8), text.contains("TweakFlags.") else { continue }
            let relative = "Sources/" + String(url.resolvingSymlinksInPath().path.dropFirst(root.path.count + 1))
            for (n, line) in text.components(separatedBy: "\n").enumerated() {
                let code = line.trimmingCharacters(in: .whitespaces)
                if code.hasPrefix("//") || code.hasPrefix("*") { continue }
                for id in ids(in: line) { out[id, default: []].append("\(relative):\(n + 1)") }
            }
        }
        return out
    }
}

/// The preview copy of the app (`SOUL_LAB_PREVIEW=1`) runs on a copy of the lab data but sees the real repos:
/// it must not write to them. Shell commands are refused, and so are git commands that change a repo.
public enum PreviewGuard {
    public static var isPreview: Bool { ProcessInfo.processInfo.environment["SOUL_LAB_PREVIEW"] == "1" }

    public static func blocks(executable: String, arguments: [String]) -> Bool {
        let name = (executable as NSString).lastPathComponent
        // Shells, build tools and the AI CLIs: the preview is for looking, not for running work.
        if ["sh", "bash", "zsh", "docker", "gh", "npm", "node", "swift", "claude", "agy", "codex"].contains(name) { return true }
        guard name == "git" else { return false }
        // Skip `-C <dir>` and `-c key=value` to find the subcommand.
        var i = 0
        while i < arguments.count, arguments[i].hasPrefix("-") {
            i += (arguments[i] == "-C" || arguments[i] == "-c") ? 2 : 1
        }
        guard i < arguments.count else { return false }
        let sub = arguments[i]
        let rest = Array(arguments.dropFirst(i + 1))
        switch sub {
        case "merge", "commit", "push", "pull", "fetch", "checkout", "switch", "restore", "reset", "stash", "clean", "rebase",
             "am", "apply", "revert", "cherry-pick", "rm", "mv", "add", "init", "clone", "gc", "prune", "update-ref":
            return true
        case "worktree":
            return rest.first.map { ["add", "remove", "prune", "move"].contains($0) } ?? false
        case "branch":
            return rest.contains { ["-d", "-D", "-m", "-M", "-f", "--delete", "--move", "--force", "-c", "-C"].contains($0) }
                || (!rest.isEmpty && !rest.contains { $0.hasPrefix("-") })
        case "tag":
            return !(rest.contains("-l") || rest.contains("--list") || rest.isEmpty)
        default:
            return false
        }
    }
}
