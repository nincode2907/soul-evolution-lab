import Foundation

/// The plan a project keeps in its own repo (ROADMAP.md, docs/plan.md…), read for the «Tổng quan» tab of projects
/// without the evolution plugin. Progress counts `- [x]` against `- [ ]` items; plain bullets are shown but not counted.
public struct ProjectRoadmap: Equatable, Sendable {
    public struct Item: Equatable, Sendable, Identifiable {
        public let id: Int
        public let text: String
        /// nil for a plain bullet (no checkbox).
        public let done: Bool?
        /// 0 for a top-level bullet, 1+ for nested ones.
        public let depth: Int
    }

    public struct Section: Equatable, Sendable, Identifiable {
        public let id: Int
        public let title: String
        public let level: Int
        public var items: [Item]

        public var doneCount: Int { items.filter { $0.done == true }.count }
        public var checkCount: Int { items.filter { $0.done != nil }.count }
    }

    /// Path of the file, relative to the repo.
    public let file: String
    /// First `# ` heading of the file, empty when it has none.
    public let title: String
    public let sections: [Section]
    public let modifiedAt: Date?

    public var doneCount: Int { sections.reduce(0) { $0 + $1.doneCount } }
    public var checkCount: Int { sections.reduce(0) { $0 + $1.checkCount } }
    /// 0…1; 0 when the plan has no checkbox.
    public var progress: Double { checkCount == 0 ? 0 : Double(doneCount) / Double(checkCount) }

    /// Checked in order. macOS file systems ignore case, so `ROADMAP.md` also finds `roadmap.md`.
    public static let candidates: [String] = [
        "ROADMAP.md",
        "PLAN.md",
        "docs/ROADMAP.md",
        "docs/PLAN.md",
        "docs/roadmap/README.md",
        "docs/plan/README.md",
    ]

    public static func load(repoPath: String, fileManager: FileManager = .default) -> ProjectRoadmap? {
        guard !repoPath.isEmpty else { return nil }
        for rel in candidates {
            let path = (repoPath as NSString).appendingPathComponent(rel)
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            let modified = (try? fileManager.attributesOfItem(atPath: path))?[.modificationDate] as? Date
            return parse(text, file: rel, modifiedAt: modified)
        }
        return nil
    }

    public static func parse(_ text: String, file: String, modifiedAt: Date? = nil) -> ProjectRoadmap {
        var title = ""
        var sections: [Section] = []
        var current = Section(id: 0, title: "", level: 0, items: [])
        var itemId = 0
        var inCode = false

        func flush() {
            if !current.items.isEmpty { sections.append(current) }
        }

        for raw in text.components(separatedBy: .newlines) {
            let line = raw.replacingOccurrences(of: "\t", with: "    ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { inCode.toggle(); continue }
            if inCode || trimmed.isEmpty { continue }

            if let heading = headingLevel(trimmed) {
                let text = String(trimmed.drop(while: { $0 == "#" })).trimmingCharacters(in: .whitespaces)
                if heading == 1, title.isEmpty, sections.isEmpty, current.items.isEmpty {
                    title = text
                    continue
                }
                flush()
                current = Section(id: sections.count + 1, title: text, level: heading, items: [])
                continue
            }

            guard let bullet = bulletBody(trimmed) else { continue }
            let indent = line.prefix(while: { $0 == " " }).count
            var body = bullet
            var done: Bool? = nil
            if body.count >= 3, body.hasPrefix("["), body[body.index(body.startIndex, offsetBy: 2)] == "]" {
                let mark = body[body.index(after: body.startIndex)]
                if mark == " " || mark == "x" || mark == "X" {
                    done = mark != " "
                    body = String(body.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                }
            }
            guard !body.isEmpty else { continue }
            itemId += 1
            current.items.append(Item(id: itemId, text: body, done: done, depth: min(indent / 2, 4)))
        }
        flush()
        return ProjectRoadmap(file: file, title: title, sections: sections, modifiedAt: modifiedAt)
    }

    private static func headingLevel(_ line: String) -> Int? {
        let hashes = line.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes), line.count > hashes, line[line.index(line.startIndex, offsetBy: hashes)] == " " else { return nil }
        return hashes
    }

    /// Text after `- `, `* `, `+ ` or `1. `; nil when the line is not a list item.
    private static func bulletBody(_ line: String) -> String? {
        for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
        }
        let digits = line.prefix(while: { $0.isNumber })
        if !digits.isEmpty {
            let rest = line.dropFirst(digits.count)
            if rest.hasPrefix(". ") || rest.hasPrefix(") ") {
                return String(rest.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }
}

/// One commit of the project's history, for the «Hành trình» tab.
public struct GitHistoryEntry: Equatable, Sendable, Identifiable {
    public var id: String { hash }
    public let hash: String
    public let subject: String
    public let author: String
    public let date: Date
    public let filesChanged: Int
    public let insertions: Int
    public let deletions: Int
}

extension GitInspector {
    /// Commits of `HEAD`, newest first, with their line counts.
    public static func history(repoPath: String, limit: Int = 200) -> [GitHistoryEntry] {
        guard let git = gitBinary(), FileManager.default.fileExists(atPath: repoPath) else { return [] }
        let out = try? ProcessRunner.run(
            executable: git,
            arguments: ["-C", repoPath, "log", "-n", "\(limit)", "--shortstat", "--format=\u{1e}%h\u{1f}%s\u{1f}%an\u{1f}%cI"],
            timeoutSeconds: 15
        )
        guard let out, out.exitCode == 0 else { return [] }
        return parseHistory(out.stdout)
    }

    /// Parses `git log --shortstat --format=<RS>%h<US>%s<US>%an<US>%cI`.
    public static func parseHistory(_ text: String) -> [GitHistoryEntry] {
        let iso = ISO8601DateFormatter()
        return text.components(separatedBy: "\u{1e}").compactMap { block in
            let lines = block.components(separatedBy: .newlines)
            guard let head = lines.first else { return nil }
            let parts = head.components(separatedBy: "\u{1f}")
            guard parts.count >= 4, let date = iso.date(from: parts[3].trimmingCharacters(in: .whitespaces)) else { return nil }
            let stat = lines.dropFirst().first { $0.contains("changed") } ?? ""
            func number(before word: String) -> Int {
                guard let r = stat.range(of: #"(\d+) \#(word)"#, options: .regularExpression) else { return 0 }
                return Int(stat[r].prefix(while: { $0.isNumber })) ?? 0
            }
            return GitHistoryEntry(
                hash: parts[0], subject: parts[1], author: parts[2], date: date,
                filesChanged: number(before: "file"), insertions: number(before: "insertion"), deletions: number(before: "deletion")
            )
        }
    }
}

// MARK: - Ticking a merged milestone

public extension ProjectRoadmap {
    /// A task only a person can tick (IdeaRoom.planMarkdown writes «_(sếp dùng thử)_»): the lab never ticks it.
    static func isOwnerTask(_ line: String) -> Bool { line.lowercased().contains("sếp dùng thử") }

    /// Ticks the open `- [ ]` tasks under the heading whose text is `milestone` (the ticket's title, «Mốc 1 · …»), down to the
    /// next heading of the same or a higher level. Owner tasks stay open. `ticked` = 0 when there is no such heading or nothing
    /// left to tick; the text is then unchanged.
    static func tickMilestone(_ text: String, milestone: String) -> (text: String, ticked: Int) {
        func norm(_ s: String) -> String {
            s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
        }
        let want = norm(milestone)
        guard !want.isEmpty else { return (text, 0) }
        var lines = text.components(separatedBy: "\n")
        var inside: Int? = nil       // level of the milestone's heading while inside it
        var ticked = 0
        for i in lines.indices {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                let level = trimmed.prefix { $0 == "#" }.count
                let title = trimmed.dropFirst(level).trimmingCharacters(in: .whitespaces)
                if let l = inside, level <= l { inside = nil }
                if inside == nil, norm(title) == want { inside = level }
                continue
            }
            guard inside != nil, !isOwnerTask(lines[i]),
                  let r = lines[i].range(of: #"^\s*[-*+]\s+\[ \]"#, options: .regularExpression) else { continue }
            let box = lines[i][r]
            lines[i].replaceSubrange(r, with: box.dropLast(2) + "x]")
            ticked += 1
        }
        return (ticked == 0 ? text : lines.joined(separator: "\n"), ticked)
    }
}
