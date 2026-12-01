import Foundation

public enum SoulEvolutionParser {
    public static func discoverRuleFiles(repoPath: String) -> [String] {
        let candidates = ["AGENTS.md", "CLAUDE.md", "GEMINI.md"]
        let fm = FileManager.default
        return candidates.filter { fm.fileExists(atPath: (repoPath as NSString).appendingPathComponent($0)) }
    }

    /// Parses `'evolution' => ['level' => 3, 'progress' => 50]` from config/soul.php.
    public static func parseEvolutionConfig(phpText: String) -> (level: Int, progress: Int) {
        let pattern = #"'evolution'\s*=>\s*\[\s*'level'\s*=>\s*(\d+)\s*,\s*'progress'\s*=>\s*(\d+)\s*\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: phpText, range: NSRange(phpText.startIndex..., in: phpText)),
              let r1 = Range(match.range(at: 1), in: phpText),
              let r2 = Range(match.range(at: 2), in: phpText),
              let lvl = Int(phpText[r1]),
              let prog = Int(phpText[r2])
        else {
            return (0, 0)
        }
        return (lvl, prog)
    }

    /// Parses `docs/evolution/state.md`.
    public static func parseStateMarkdown(_ text: String) -> (updatedAt: String, whereWeAre: [String], nextSteps: [NextStepRow], waitingOwner: [String]) {
        var updatedAt = ""
        var whereWeAre: [String] = []
        var nextSteps: [NextStepRow] = []
        var waitingOwner: [String] = []

        enum Section { case none, whereAreWe, nextSteps, waiting }
        var section: Section = .none

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Cập nhật:") {
                updatedAt = line.replacingOccurrences(of: "Cập nhật:", with: "").trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("## Đang ở đâu") {
                section = .whereAreWe
            } else if line.hasPrefix("## Việc kế tiếp") {
                section = .nextSteps
            } else if line.hasPrefix("## Chờ sếp quyết") {
                section = .waiting
            } else if line.hasPrefix("## ") {
                section = .none
            } else {
                switch section {
                case .whereAreWe:
                    if line.hasPrefix("- ") {
                        whereWeAre.append(String(line.dropFirst(2)))
                    }
                case .waiting:
                    if line.hasPrefix("- ") {
                        waitingOwner.append(String(line.dropFirst(2)))
                    }
                case .nextSteps:
                    let cols = splitMarkdownRow(line)
                    if cols.count >= 4, cols[0] != "#", !cols[0].hasPrefix("---") {
                        nextSteps.append(NextStepRow(index: cols[0], task: cols[1], status: cols[2], nextAction: cols[3]))
                    }
                case .none:
                    break
                }
            }
        }
        return (updatedAt, whereWeAre, nextSteps, waitingOwner)
    }

    /// Parses `docs/evolution/levels.md` for the 7 levels table and Level 3 gates table.
    public static func parseLevelsMarkdown(_ text: String) -> (levels: [LevelInfo], level3Gates: [GateInfo]) {
        var levels: [LevelInfo] = []
        var gates: [GateInfo] = []

        enum Section { case none, overview, level3 }
        var section: Section = .none

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## Soul đang ở cấp") {
                section = .overview
            } else if line.hasPrefix("### Cấp 3") {
                section = .level3
            } else if line.hasPrefix("## ") || line.hasPrefix("### ") {
                section = .none
            } else {
                let cols = splitMarkdownRow(line)
                if section == .overview, cols.count >= 4, let lvl = Int(cols[0]) {
                    levels.append(LevelInfo(level: lvl, name: cols[1], usage: cols[2], status: cols[3]))
                } else if section == .level3, cols.count >= 4, cols[0] != "Cửa phải qua", !cols[0].hasPrefix("---") {
                    let scoreParts = cols[3].split(separator: "/").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                    let score = scoreParts.first ?? 0
                    let maxScore = scoreParts.count > 1 ? scoreParts[1] : 25
                    gates.append(GateInfo(name: cols[0], threshold: cols[1], current: cols[2], score: score, maxScore: maxScore))
                }
            }
        }
        return (levels, gates)
    }

    /// Parses `docs/evolution/decisions.md` (N1–N6 principles and Q1–Qn decisions).
    public static func parseDecisionsMarkdown(_ text: String) -> [DecisionEntry] {
        var entries: [DecisionEntry] = []
        enum Section { case none, principles, decisions }
        var section: Section = .none

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## Nguyên tắc gốc") {
                section = .principles
            } else if line.hasPrefix("## Quyết định đã chốt") {
                section = .decisions
            } else if line.hasPrefix("## ") {
                section = .none
            } else if section != .none {
                let cols = splitMarkdownRow(line)
                if cols.count >= 3, cols[0] != "Mã", !cols[0].hasPrefix("---") {
                    entries.append(DecisionEntry(
                        code: cols[0],
                        dateOrSource: section == .principles ? cols[2] : cols[1],
                        text: section == .principles ? cols[1] : cols[2],
                        isPrinciple: section == .principles
                    ))
                }
            }
        }
        return entries
    }

    /// Loads full evolution snapshot from a SoulCore repository path.
    public static func loadSnapshot(repoPath: String) -> EvolutionStateSnapshot {
        let base = URL(fileURLWithPath: repoPath, isDirectory: true)
        let soulPhp = (try? String(contentsOf: base.appendingPathComponent("config/soul.php"), encoding: .utf8)) ?? ""
        let stateMd = (try? String(contentsOf: base.appendingPathComponent("docs/evolution/state.md"), encoding: .utf8)) ?? ""
        let levelsMd = (try? String(contentsOf: base.appendingPathComponent("docs/evolution/levels.md"), encoding: .utf8)) ?? ""

        let cfg = parseEvolutionConfig(phpText: soulPhp)
        let st = parseStateMarkdown(stateMd)
        let lv = parseLevelsMarkdown(levelsMd)

        return EvolutionStateSnapshot(
            level: cfg.level,
            progress: cfg.progress,
            updatedAt: st.updatedAt,
            whereWeAre: st.whereWeAre,
            nextSteps: st.nextSteps,
            waitingOwner: st.waitingOwner,
            rawStateMarkdown: stateMd,
            levels: lv.levels,
            level3Gates: lv.level3Gates,
            levelsHash: LabPaths.sha256Hex(levelsMd),
            levelsMarkdown: levelsMd
        )
    }

    /// Loads decisions preferring `git show main:docs/evolution/decisions.md` (design §2.5), falling back to disk.
    public static func loadDecisions(repoPath: String, defaultBranch: String = "main") -> [DecisionEntry] {
        if let git = GitInspector.gitBinary(),
           let out = try? ProcessRunner.run(executable: git, arguments: ["-C", repoPath, "show", "\(defaultBranch):docs/evolution/decisions.md"], timeoutSeconds: 10),
           out.exitCode == 0, !out.stdout.isEmpty {
            return parseDecisionsMarkdown(out.stdout)
        }
        let url = URL(fileURLWithPath: repoPath).appendingPathComponent("docs/evolution/decisions.md")
        let md = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        return parseDecisionsMarkdown(md)
    }

    /// Parses recent dated sections (`## DD/MM/YYYY — ...`) from `docs/evolution/lead-log.md`.
    public static func parseLeadLogMarkdown(_ text: String, limit: Int = 12) -> [LeadLogEntry] {
        var entries: [LeadLogEntry] = []
        var currentDate = ""
        var currentTitle = ""
        var currentBullets: [String] = []

        func flush() {
            guard !currentTitle.isEmpty else { return }
            entries.append(LeadLogEntry(
                id: "\(entries.count)-\(currentDate)-\(currentTitle.prefix(20))",
                date: currentDate,
                title: currentTitle,
                bullets: Array(currentBullets.prefix(4))
            ))
            currentDate = ""
            currentTitle = ""
            currentBullets = []
        }

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## ") {
                flush()
                let header = String(line.dropFirst(3))
                if let sep = header.range(of: " — ") {
                    currentDate = String(header[..<sep.lowerBound]).trimmingCharacters(in: .whitespaces)
                    currentTitle = String(header[sep.upperBound...]).trimmingCharacters(in: .whitespaces)
                } else {
                    currentDate = ""
                    currentTitle = header
                }
            } else if !currentTitle.isEmpty && line.hasPrefix("- ") {
                currentBullets.append(String(line.dropFirst(2)))
            }
        }
        flush()
        return Array(entries.suffix(limit).reversed())
    }

    public static func loadLeadLog(repoPath: String, limit: Int = 12) -> [LeadLogEntry] {
        let url = URL(fileURLWithPath: repoPath).appendingPathComponent("docs/evolution/lead-log.md")
        guard let md = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return parseLeadLogMarkdown(md, limit: limit)
    }

    /// Parses `eval/base-suite-v1-variants.json` (Q11 — 25 variants pending owner approval).
    public static func parseVariantsJSON(_ data: Data) -> [VariantCandidate] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let groups = root["groups"] as? [[String: Any]] else {
            return []
        }
        var out: [VariantCandidate] = []
        for grp in groups {
            let gid = (grp["id"] as? String) ?? ""
            let gtitle = (grp["title"] as? String) ?? ""
            let variants = (grp["variants"] as? [[String: Any]]) ?? []
            for v in variants {
                guard let vid = v["id"] as? String else { continue }
                let seed = (v["seed_turns"] as? String) ?? ""
                let failure = (v["failure"] as? String) ?? ""
                let difficulty = (v["difficulty"] as? String) ?? ""
                let kind = (v["kind"] as? String) ?? ""

                var sample = ""
                if let gp = v["gate_probe"] as? [String: Any],
                   let pub = gp["public"] as? [[String: Any]],
                   let first = pub.first {
                    let owner = (first["owner"] as? String) ?? ""
                    let query = (first["query"] as? String) ?? ""
                    sample = "Sếp: \"\(owner)\" → Query: \"\(query)\""
                } else if let turns = v["turns"] as? [[String: Any]],
                          let first = turns.first,
                          let msg = first["owner"] as? String {
                    sample = "Sếp: \"\(msg)\""
                } else if let prompt = v["prompt"] as? String {
                    sample = prompt
                }

                out.append(VariantCandidate(
                    id: vid,
                    groupId: gid,
                    groupTitle: gtitle,
                    seedTurns: seed,
                    failure: failure,
                    difficulty: difficulty,
                    kind: kind,
                    samplePrompt: sample
                ))
            }
        }
        return out
    }

    public static func loadVariants(repoPath: String) -> [VariantCandidate] {
        let url = URL(fileURLWithPath: repoPath).appendingPathComponent("eval/base-suite-v1-variants.json")
        guard let data = try? Data(contentsOf: url) else { return [] }
        return parseVariantsJSON(data)
    }

    private static func splitMarkdownRow(_ line: String) -> [String] {
        guard line.hasPrefix("|") && line.hasSuffix("|") else { return [] }
        let inner = line.dropFirst().dropLast()
        return inner.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
