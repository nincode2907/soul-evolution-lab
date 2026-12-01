import Foundation

// MARK: - Tab «So sánh»: what Soul answered the same message in each version

/// One message of the owner and Soul's answer to it, as a measurement on the real model recorded it.
public struct AnswerTurn: Codable, Equatable, Sendable {
    public let input: String
    public let answer: String
}

/// One task of one measurement run (one repeat).
public struct AnswerSample: Identifiable, Equatable, Sendable {
    public let id: String
    public let suite: String
    public let startedAt: Date?
    public let model: String
    public let pass: Bool?
    public let repeatIndex: Int
    public let turns: [AnswerTurn]
    public let resultPath: String
    /// «Cấp 3 · 71%» from the level table that was current when the run started; nil before the 7-level table (19/11/2026).
    public var levelLabel: String?
    /// «Vòng 2 #14 · Trước» when the lab itself ran this measurement.
    public var labTag: String?
}

/// Every recorded answer of one task id, newest first.
public struct AnswerTask: Identifiable, Equatable, Sendable {
    public let id: String
    public let ability: String
    public let suites: [String]
    public let samples: [AnswerSample]

    /// The owner's messages of the newest sample (what the conversation is about).
    public var inputs: [String] { samples.first?.turns.map(\.input) ?? [] }
    public var latestPass: Bool? { samples.first?.pass }
}

/// When the 7-level table said which level and progress (from the git history of `docs/evolution/levels.md`).
public struct LevelTimeline: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public let date: Date
        public let level: Int
        public let progress: Int
    }

    public let entries: [Entry]

    public init(entries: [Entry]) {
        self.entries = entries.sorted { $0.date < $1.date }
    }

    public static let empty = LevelTimeline(entries: [])

    public func entry(at date: Date) -> Entry? {
        entries.last { $0.date <= date }
    }

    public func label(at date: Date) -> String? {
        entry(at: date).map { "Cấp \($0.level) · \($0.progress)%" }
    }

    /// «Soul đang ở cấp 3, tiến độ 71%»: the heading the level table has carried since 19/11/2026.
    public static func parseHeading(_ markdown: String) -> (level: Int, progress: Int)? {
        let pattern = #"[Cc]ấp\s+(\d+)\s*,\s*tiến độ\s+(\d+)\s*%"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: markdown, range: NSRange(markdown.startIndex..., in: markdown)),
              let l = Range(m.range(at: 1), in: markdown), let p = Range(m.range(at: 2), in: markdown),
              let level = Int(markdown[l]), let progress = Int(markdown[p]) else { return nil }
        return (level, progress)
    }

    public static func load(repoPath: String, file: String = "docs/evolution/levels.md") -> LevelTimeline {
        guard let git = GitInspector.gitBinary(),
              let log = try? ProcessRunner.run(executable: git, arguments: ["-C", repoPath, "log", "--format=%H %aI", "--", file], timeoutSeconds: 15),
              log.exitCode == 0 else { return .empty }
        let iso = ISO8601DateFormatter()
        var entries: [Entry] = []
        for line in log.stdout.split(separator: "\n").prefix(80) {
            let parts = line.split(separator: " ")
            guard parts.count == 2, let date = iso.date(from: String(parts[1])),
                  let show = try? ProcessRunner.run(executable: git, arguments: ["-C", repoPath, "show", "\(parts[0]):\(file)"], timeoutSeconds: 10),
                  show.exitCode == 0, let h = parseHeading(show.stdout) else { continue }
            entries.append(Entry(date: date, level: h.level, progress: h.progress))
        }
        return LevelTimeline(entries: entries)
    }
}

public enum AnswerHistory {
    /// Where a project's eval scripts write their results.
    public static func resultRoots(repoPath: String, paths: LabPaths, projectId: String) -> [URL] {
        [
            URL(fileURLWithPath: repoPath).appendingPathComponent("storage/app/private/eval", isDirectory: true),
            paths.resultsArchiveDir.appendingPathComponent(projectId, isDirectory: true),
        ]
    }

    /// Keeps a copy of a `result.json` the lab measured, with which item and phase it was, so the answers survive the worktree
    /// (an «after» run writes into the worktree, which is deleted after merge or discard).
    public static func archive(resultPath: String, paths: LabPaths, projectId: String, item: ImprovementItem, phase: String, commit: String) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: resultPath) else { return }
        let stamp = Int(Date().timeIntervalSince1970)
        let dir = paths.resultsArchiveDir.appendingPathComponent(projectId, isDirectory: true)
            .appendingPathComponent("item\(item.id)-\(phase)-\(stamp)-\(UUID().uuidString.prefix(4))", isDirectory: true)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.copyItem(at: URL(fileURLWithPath: resultPath), to: dir.appendingPathComponent("result.json"))
            let meta: [String: Any] = [
                "item_id": item.id, "cycle": item.cycleLabel, "phase": phase, "commit": commit, "source": resultPath,
            ]
            let data = try JSONSerialization.data(withJSONObject: meta, options: [.sortedKeys])
            try data.write(to: dir.appendingPathComponent("lab-meta.json"))
        } catch {
            // The measurement itself is stored either way; a missing copy only leaves the «So sánh» tab without this run.
        }
    }

    /// «Vòng 2 #14 · Trước» from the `lab-meta.json` next to an archived result.
    static func labTag(forResultAt url: URL) -> String? {
        let metaURL = url.deletingLastPathComponent().appendingPathComponent("lab-meta.json")
        guard let data = FileManager.default.contents(atPath: metaURL.path),
              let meta = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let cycle = meta["cycle"] as? String ?? ""
        let item = (meta["item_id"] as? Int).map { " #\($0)" } ?? ""
        let phase = (meta["phase"] as? String) == "after" ? "Sau sửa" : "Trước sửa"
        return "\(cycle)\(item) · \(phase)"
    }

    /// Reads the answers of one `result.json`: rows under `runs[].rows` (or top-level `rows`); a multi-turn task keeps its
    /// messages in `turns`. Rows without an answer (a task that never ran) are skipped.
    public static func parse(_ data: Data, resultPath: String) -> [(task: String, ability: String, sample: AnswerSample)] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        let runs: [[String: Any]]
        if let r = root["runs"] as? [[String: Any]] {
            runs = r
        } else if let rows = root["rows"] as? [[String: Any]] {
            runs = [["rows": rows]]
        } else {
            return []
        }
        let suite = (root["suite"] as? String) ?? URL(fileURLWithPath: resultPath).deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
        let model = (root["model"] as? String) ?? ""
        let started = (root["run_started"] as? String).flatMap(parseDate)
        var out: [(String, String, AnswerSample)] = []
        for (index, run) in runs.enumerated() {
            for row in (run["rows"] as? [[String: Any]]) ?? [] {
                guard let id = row["id"] as? String else { continue }
                var turns: [AnswerTurn] = []
                if let ts = row["turns"] as? [[String: Any]], !ts.isEmpty {
                    turns = ts.compactMap(turn)
                } else if let t = turn(row) {
                    turns = [t]
                }
                guard turns.contains(where: { !$0.answer.isEmpty }) else { continue }
                let sample = AnswerSample(
                    id: "\(resultPath)#\(id)#\(index)", suite: suite, startedAt: started, model: model,
                    pass: row["pass"] as? Bool, repeatIndex: index + 1, turns: turns, resultPath: resultPath
                )
                out.append((id, (row["ability"] as? String) ?? "", sample))
            }
        }
        return out
    }

    private static func turn(_ obj: [String: Any]) -> AnswerTurn? {
        let input = text(obj["input"])
        let answer = text(obj["answer"])
        guard !input.isEmpty || !answer.isEmpty else { return nil }
        return AnswerTurn(input: input, answer: answer)
    }

    private static func text(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let a = v as? [String] { return a.joined(separator: "\n") }
        return ""
    }

    static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }

    /// Every task with every recorded answer, the task answered most recently first. The same run found twice (the repo's file and
    /// the lab's archived copy) counts once and keeps the lab's tag.
    public static func scan(roots: [URL], timeline: LevelTimeline) -> [AnswerTask] {
        let fm = FileManager.default
        var byTask: [String: (ability: String, samples: [AnswerSample])] = [:]
        var seen: [String: Int] = [:]  // run key → index in byTask[task].samples
        for root in roots {
            guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walker where url.lastPathComponent == "result.json" {
                guard let data = fm.contents(atPath: url.path) else { continue }
                let tag = labTag(forResultAt: url)
                for (task, ability, s) in parse(data, resultPath: url.path) {
                    var sample = s
                    sample.labTag = tag
                    if let d = sample.startedAt { sample.levelLabel = timeline.label(at: d) }
                    let key = "\(task)|\(sample.suite)|\(sample.startedAt?.timeIntervalSince1970 ?? 0)|\(sample.repeatIndex)"
                    var entry = byTask[task] ?? (ability, [])
                    if entry.ability.isEmpty { entry.ability = ability }
                    if let i = seen[key] {
                        if tag != nil { entry.samples[i] = sample }
                    } else {
                        seen[key] = entry.samples.count
                        entry.samples.append(sample)
                    }
                    byTask[task] = entry
                }
            }
        }
        return byTask.map { id, e in
            let samples = e.samples.sorted {
                let a = $0.startedAt ?? .distantPast, b = $1.startedAt ?? .distantPast
                return a != b ? a > b : $0.repeatIndex < $1.repeatIndex
            }
            let suites = Array(Set(samples.map(\.suite))).sorted()
            return AnswerTask(id: id, ability: e.ability, suites: suites, samples: samples)
        }
        .sorted { ($0.samples.first?.startedAt ?? .distantPast) > ($1.samples.first?.startedAt ?? .distantPast) }
    }

    /// One sample per level milestone («Cấp 3 · 50%», «Cấp 3 · 71%», …; the newest of each), newest first.
    /// A lab-tagged run («Trước sửa» / «Sau sửa») is always kept: it is the before/after pair of a round.
    public static func latestPerLevel(_ samples: [AnswerSample]) -> [AnswerSample] {
        var seen = Set<String>()
        return samples.filter { s in
            if s.labTag != nil { return true }
            return seen.insert(s.levelLabel ?? "Trước thang 7 cấp").inserted
        }
    }
}
