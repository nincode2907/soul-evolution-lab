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
