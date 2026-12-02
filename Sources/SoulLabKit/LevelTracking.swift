import Foundation

/// What can move a gate of `levels.md`. Read from the words of the threshold itself, so it is the lab's reading, shown as such.
public enum GateDriver: String, Codable, Sendable, CaseIterable {
    case round        // an improvement round measured on a suite
    case calendar     // days or weeks have to pass
    case ownerUse     // the owner himself has to use the feature
    case unclassified

    public var label: String {
        switch self {
        case .round: return "vòng cải tiến"
        case .calendar: return "thời gian"
        case .ownerUse: return "sếp dùng thật"
        case .unclassified: return "chưa rõ"
        }
    }
}

public struct LevelGateRow: Equatable, Sendable, Identifiable {
    public let level: Int
    public let name: String
    public let threshold: String
    /// The «Hiện có» cell of levels.md, verbatim.
    public let current: String
    public let score: Int?
    public let maxScore: Int?
    public let drivers: [GateDriver]
    /// Command whose output is the evidence for this gate (read-only), if the project has one.
    public let evidenceCommand: String?
    public var id: String { "\(level)-\(name)" }
}

public struct StoredCommandOutput: Codable, Equatable, Sendable {
    public let command: String
    public let output: String
    public let recordedAt: String
}

/// The result of `soul:reliability-report --json`, reduced to what the reliability gate reads.
public struct ReliabilityEvidence: Equatable, Sendable {
    public let streakDays: Int
    public let activeDays: Int
    public let requiredDays: Int
    public let requiredRate: Int
    public let met: Bool?
    public let from: String?
    public let to: String?

    public var summary: String {
        "chuỗi ngày liên tiếp ≥\(requiredRate)%: \(streakDays)/\(requiredDays) ngày (\(activeDays) ngày có lượt)\(met.map { $0 ? ", cửa ĐẠT" : ", cửa CHƯA ĐẠT" } ?? "")"
    }

    public static func parse(_ json: String) -> ReliabilityEvidence? {
        guard let d = json.data(using: .utf8), let root = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let run = root["longest_run"] as? [String: Any], let t = root["threshold"] as? [String: Any] else { return nil }
        func n(_ v: Any?) -> Int { (v as? Int) ?? Int("\(v ?? "")") ?? 0 }
        return ReliabilityEvidence(
            streakDays: n(run["days"]), activeDays: n(run["active_days"]), requiredDays: n(t["days"]), requiredRate: n(t["rate"]),
            met: t["met"] as? Bool, from: run["from"] as? String, to: run["to"] as? String
        )
    }
}

public enum LevelTracking {
    /// Reads every gate table of `levels.md`: a `### Cấp N` heading followed by `| Cửa phải qua | Ngưỡng | Hiện có | [Điểm] |`.
    public static func parseGates(levelsMarkdown: String) -> [LevelGateRow] {
        var rows: [LevelGateRow] = []
        var level = 0
        for raw in levelsMarkdown.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("### Cấp "), let n = Int(line.dropFirst("### Cấp ".count).prefix { $0.isNumber }) {
                level = n
                continue
            }
            if line.hasPrefix("## ") || (line.hasPrefix("### ") && !line.hasPrefix("### Cấp ")) { level = 0; continue }
            guard level > 0, line.hasPrefix("|"), line.hasSuffix("|") else { continue }
            let cols = line.dropFirst().dropLast().split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard cols.count >= 3, cols[0] != "Cửa phải qua", !cols[0].hasPrefix("---"), !cols[0].hasPrefix(":--") else { continue }
            var score: Int?, maxScore: Int?
            if cols.count >= 4 {
                let parts = cols[3].split(separator: "/").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                score = parts.first
                maxScore = parts.count > 1 ? parts[1] : nil
            }
            rows.append(LevelGateRow(
                level: level, name: cols[0], threshold: cols[1], current: cols[2], score: score, maxScore: maxScore,
                drivers: drivers(forThreshold: cols[1]), evidenceCommand: evidenceCommand(forGate: cols[0])
            ))
        }
        return rows
    }

    public static func drivers(forThreshold t: String) -> [GateDriver] {
        let s = t.lowercased()
        var out: [GateDriver] = []
        if s.range(of: #"\d+ ngày|\d+ tuần|bốn tuần|ba tháng|3 tháng|30 ngày|liên tiếp"#, options: .regularExpression) != nil { out.append(.calendar) }
        if s.contains("sếp dùng") || s.contains("sếp duyệt") || s.contains("được sếp") || s.contains("sếp không phải") { out.append(.ownerUse) }
        if s.range(of: #"\d+\s*%|bộ|đo|mục tiêu|công cụ lỗi|đối chứng|tìm đúng|báo nhầm"#, options: .regularExpression) != nil { out.append(.round) }
        return out.isEmpty ? [.unclassified] : out
    }

    static func evidenceCommand(forGate name: String) -> String? {
        let n = name.lowercased()
        if n.contains("độ tin cậy") { return "docker compose exec app php artisan soul:reliability-report --days=14 --json" }
        if n.contains("công cụ") { return "đếm tool_runs (sếp chạy; bảng chưa cấp cho tài khoản chỉ đọc)" }
        if n.contains("ký ức") { return "bash scripts/eval/base-suite.sh --suite=/app/eval/memory-proposal-suite-v1.json (qua lab, có xác nhận)" }
        if n.contains("bộ 20 việc") { return "bash scripts/eval/base-suite.sh (qua lab, có xác nhận)" }
        return nil
    }

    /// One summary sentence: how many gates each kind of mover has. It does NOT guess a number of rounds: levels.md does not say how many
    /// points a round is worth, so any such number would be invented.
    public static func moverSummary(_ rows: [LevelGateRow]) -> String {
        func count(_ d: GateDriver) -> Int { rows.filter { $0.drivers.contains(d) }.count }
        return "\(rows.count) cửa: \(count(.round)) cần vòng cải tiến, \(count(.calendar)) cần thời gian trôi qua, \(count(.ownerUse)) cần sếp dùng thật. Lab không ước lượng số vòng còn lại vì levels.md không ghi một vòng đáng bao nhiêu điểm."
    }
}

public struct LevelEvidenceStore: Sendable {
    public let db: LabDatabase
    public init(db: LabDatabase) { self.db = db }

    public func save(projectId: String, command: String, output: String) throws {
        let item = StoredCommandOutput(command: command, output: String(output.prefix(40_000)), recordedAt: ISO8601DateFormatter().string(from: Date()))
        try db.appendRecord(projectId: projectId, kind: "level_evidence", key: command, payloadJSON: String(data: try JSONEncoder().encode(item), encoding: .utf8) ?? "{}")
    }

    public func latest(projectId: String, command: String) -> StoredCommandOutput? {
        guard let r = (try? db.records(kind: "level_evidence", projectId: projectId))?.last(where: { $0.key == command }) else { return nil }
        return try? JSONDecoder().decode(StoredCommandOutput.self, from: Data(r.payloadJSON.utf8))
    }
}

// MARK: - Re-testing a gate on Soul's real model (Overview «4 cửa cần qua»)

/// Whether a measurement meets a gate's threshold. The lab says «đạt / chưa đạt» from the numbers; the gate's points stay the
/// lead's, in levels.md (the lab does not know how the lead turns numbers into points, so it never invents a score).
public struct GateVerdict: Equatable, Sendable {
    public let met: Bool?
    public let line: String
}

public extension LevelTracking {
    /// The suite that measures a gate, for the gates a test can move. Reliability (14 days of real chat) and real tools
    /// (the owner's own use) have none: no test moves them.
    static func testSuite(forGate name: String) -> String? {
        let n = name.lowercased()
        if n.contains("ký ức") { return "memory-proposal-suite-v1" }
        if n.contains("bộ 20 việc") || n.contains("việc đơn") { return "base-suite-v1" }
        return nil
    }

    /// Why a gate cannot be re-tested by a model run.
    static func untestableReason(forGate name: String) -> String {
        let n = name.lowercased()
        if n.contains("tin cậy") { return "Cần 14 ngày chat thật liên tiếp, test không thay được" }
        if n.contains("công cụ") { return "Cần sếp tự dùng mỗi công cụ ít nhất 3 lần" }
        return "Chưa có bộ đo cho cửa này"
    }

    /// «label a/b» summed over every line; «label a» without a total adds to the count only.
    static func sumCounts(_ lines: [String], label: String) -> (count: Int, of: Int) {
        guard let re = try? NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: label) + #"\s+(\d+)(?:/(\d+))?"#) else { return (0, 0) }
        var count = 0, of = 0
        for line in lines {
            for m in re.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                if let r = Range(m.range(at: 1), in: line) { count += Int(line[r]) ?? 0 }
                if let r = Range(m.range(at: 2), in: line) { of += Int(line[r]) ?? 0 }
            }
        }
        return (count, of)
    }

    /// Base suite: pass rate against the gate's 90 %. Memory proposals: wrongful refusals («từ chối oan a/b») under 5 %.
    static func verdict(gateName: String, run: BaseSuiteRun) -> GateVerdict {
        let suite = testSuite(forGate: gateName)
        if suite == "memory-proposal-suite-v1" {
            // A chunked run writes one summary line per chunk: the counts are summed over every line (02/12: the first chunk
            // alone said 1/12, the whole run was 3/35).
            let lines = run.detail?.summaryLines ?? []
            let oan = sumCounts(lines, label: "từ chối oan"), nham = sumCounts(lines, label: "nhận nhầm"), sai = sumCounts(lines, label: "nội dung sai")
            guard oan.of > 0 else { return GateVerdict(met: nil, line: "\(run.score)/\(run.total) ca đạt") }
            let pct = Double(oan.count) / Double(oan.of) * 100
            var line = String(format: "từ chối oan %d/%d (%.1f%%) · ngưỡng dưới 5%%", oan.count, oan.of, pct).replacingOccurrences(of: ".", with: ",")
            if nham.of > 0 { line += " · nhận nhầm \(nham.count)/\(nham.of)" }
            if sai.count > 0 { line += " · nội dung sai \(sai.count)" }
            return GateVerdict(met: pct < 5, line: line)
        }
        guard run.total > 0 else { return GateVerdict(met: nil, line: "Chưa có ca nào đo được") }
        let pct = Double(run.score) / Double(run.total) * 100
        return GateVerdict(met: pct >= 90, line: String(format: "%d/%d việc đạt (%.0f%%) · ngưỡng từ 90%%", run.score, run.total, pct))
    }
}

/// Models Soul can be asked to answer with in a measurement: the one in the project's `.env` first, then the catalogue the lab
/// keeps from codex-server (Soul's gateway). The gateway may still refuse a model; the measurement then shows the error.
public enum SoulModelCatalog {
    /// `SOUL_MODEL_ID` of the project's `.env`; only that line is read.
    public static func configuredModel(repoPath: String) -> String? {
        guard let text = try? String(contentsOfFile: (repoPath as NSString).appendingPathComponent(".env"), encoding: .utf8) else { return nil }
        for line in text.components(separatedBy: .newlines) where line.hasPrefix("SOUL_MODEL_ID=") {
            let v = line.dropFirst("SOUL_MODEL_ID=".count).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            return v.isEmpty ? nil : v
        }
        return nil
    }

    public static func options(repoPath: String, paths: LabPaths) -> [(id: String, label: String)] {
        var out: [(String, String)] = []
        if let data = FileManager.default.contents(atPath: paths.modelsCatalogURL.path),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let models = obj["models"] as? [[String: Any]] {
            for m in models {
                guard let id = m["id"] as? String, m["status"] as? String != "retired" else { continue }
                let hasPrice = ((m["specs"] as? [String: Any])?["api_price"] as? [String: Any])?["input_per_million"] != nil
                guard hasPrice else { continue }
                out.append((id, (m["name"] as? String) ?? id))
            }
        }
        if let current = configuredModel(repoPath: repoPath) {
            let name = out.first { $0.0 == current }?.1 ?? current
            out.removeAll { $0.0 == current }
            out.insert((current, "\(name) (đang dùng)"), at: 0)
        }
        return out
    }
}
