import Foundation

/// Planning several items of one round at once (owner: «confirm trước»): each item shows its task, type, estimated calls and conflict
/// risk; the owner approves all, a subset or none. Nothing that spends tokens or model calls starts from this screen by itself.
public struct BatchItemSpec: Equatable, Sendable, Identifiable {
    public let itemId: Int64
    public let title: String
    public let kind: ItemKind
    public let task: String
    public var expectedFiles: [String]
    public var ownSuites: [String]
    public var estimatedCalls: Int
    public var id: Int64 { itemId }

    public init(itemId: Int64, title: String, kind: ItemKind, task: String, expectedFiles: [String], ownSuites: [String] = [], estimatedCalls: Int) {
        self.itemId = itemId
        self.title = title
        self.kind = kind
        self.task = task
        self.expectedFiles = expectedFiles
        self.ownSuites = ownSuites
        self.estimatedCalls = estimatedCalls
    }
}

public enum ConflictLevel: Int, Comparable, Sendable {
    case none = 0, low, medium, high
    public static func < (a: ConflictLevel, b: ConflictLevel) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .none: return "không thấy"
        case .low: return "thấp (cùng thư mục)"
        case .medium: return "vừa (cùng file)"
        case .high: return "cao (file dùng chung)"
        }
    }
}

public struct ConflictRisk: Equatable, Sendable {
    public let with: Int64
    public let level: ConflictLevel
    public let files: [String]
}

public struct BatchRow: Equatable, Sendable, Identifiable {
    public let spec: BatchItemSpec
    public let hotFiles: [String]
    public let conflicts: [ConflictRisk]
    /// 1-based position in the merge order.
    public let mergeOrder: Int
    /// Items that must merge before this one AND conflict with it: after each of them the lab re-syncs and re-measures this item.
    public let remeasureAfter: [Int64]
    public var id: Int64 { spec.itemId }
    public var worstConflict: ConflictLevel { conflicts.map(\.level).max() ?? .none }
}

public struct BatchPlan: Equatable, Sendable {
    public let rows: [BatchRow]
    public let totalCalls: Int
    public let warnings: [String]
    public var mergeOrder: [Int64] { rows.sorted { $0.mergeOrder < $1.mergeOrder }.map(\.spec.itemId) }
}

public enum RoundPlanner {
    /// Path-like tokens under the heading «Các file dự kiến sửa» of a plan card (the plan asks for it, see `ImprovementEngine.preparePlanPacket`).
    public static func expectedFiles(fromPlanCard text: String) -> [String] {
        var inSection = false
        var found: [String] = []
        for line in text.components(separatedBy: .newlines) {
            let lower = line.lowercased()
            if lower.contains("file dự kiến") || lower.contains("files dự kiến") || lower.contains("các file") && lower.contains("sửa") {
                inSection = true
            } else if inSection, line.range(of: #"^\s*(#{1,4}\s|\(?\d\)[ .]|\d\.\s+\*\*)"#, options: .regularExpression) != nil, !lower.contains("file") {
                inSection = false
            }
            guard inSection else { continue }
            var rest = Substring(line)
            while let r = rest.range(of: #"[A-Za-z0-9_][A-Za-z0-9_./-]*\.(?:php|json|md|sh|swift|js|mjs|ts|sql|yml|yaml)\b"#, options: .regularExpression) {
                let token = String(rest[r])
                if token.contains("/") || token.contains(".") { found.append(token) }
                rest = rest[r.upperBound...]
            }
        }
        var seen = Set<String>()
        return found.filter { seen.insert($0).inserted }
    }

    static func directory(of path: String) -> String {
        (path as NSString).deletingLastPathComponent
    }

    /// A hot file is matched on its full relative path or its file name (plans often name a file without the directory).
    public static func hotFiles(in files: [String], hot: [String]) -> [String] {
        files.filter { f in hot.contains { $0 == f || f.hasSuffix("/" + ($0 as NSString).lastPathComponent) || ($0 as NSString).lastPathComponent == f } }
    }

    public static func conflict(_ a: BatchItemSpec, _ b: BatchItemSpec, hot: [String]) -> ConflictRisk {
        let aSet = Set(a.expectedFiles.map { ($0 as NSString).lastPathComponent })
        let sharedByName = b.expectedFiles.filter { aSet.contains(($0 as NSString).lastPathComponent) }
        if !sharedByName.isEmpty {
            let hotShared = hotFiles(in: sharedByName, hot: hot)
            return ConflictRisk(with: b.itemId, level: hotShared.isEmpty ? .medium : .high, files: Array(Set(sharedByName)).sorted())
        }
        let aDirs = Set(a.expectedFiles.map(directory).filter { !$0.isEmpty })
        let sameDir = b.expectedFiles.filter { aDirs.contains(directory(of: $0)) }
        if !sameDir.isEmpty { return ConflictRisk(with: b.itemId, level: .low, files: Array(Set(sameDir.map(directory))).sorted()) }
        return ConflictRisk(with: b.itemId, level: .none, files: [])
    }

    public static func build(specs: [BatchItemSpec], config: RoundConfig) -> BatchPlan {
        var conflicts: [Int64: [ConflictRisk]] = [:]
        for a in specs {
            for b in specs where a.itemId != b.itemId {
                let c = conflict(a, b, hot: config.hotFiles)
                if c.level != .none { conflicts[a.itemId, default: []].append(c) }
            }
        }
        // Merge order: the smallest blast radius first (fewest shared hot files, then fewest files, then cheapest), so the items that
        // touch shared files rebase on an already-measured main instead of the other way round.
        let ordered = specs.sorted { x, y in
            let hx = hotFiles(in: x.expectedFiles, hot: config.hotFiles).count, hy = hotFiles(in: y.expectedFiles, hot: config.hotFiles).count
            if hx != hy { return hx < hy }
            if x.expectedFiles.count != y.expectedFiles.count { return x.expectedFiles.count < y.expectedFiles.count }
            if x.estimatedCalls != y.estimatedCalls { return x.estimatedCalls < y.estimatedCalls }
            return x.itemId < y.itemId
        }
        let position = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($1.itemId, $0 + 1) })
        let rows = specs.map { s -> BatchRow in
            let mine = conflicts[s.itemId] ?? []
            let before = mine.filter { (position[$0.with] ?? 0) < (position[s.itemId] ?? 0) && $0.level >= .medium }.map(\.with)
            return BatchRow(spec: s, hotFiles: hotFiles(in: s.expectedFiles, hot: config.hotFiles), conflicts: mine, mergeOrder: position[s.itemId] ?? 0, remeasureAfter: before.sorted())
        }
        let total = specs.reduce(0) { $0 + $1.estimatedCalls }
        var warnings: [String] = []
        for r in rows where r.spec.expectedFiles.isEmpty { warnings.append("Mục #\(r.spec.itemId) chưa khai file dự kiến sửa: không đánh giá được xung đột.") }
        for r in rows where r.worstConflict == .high { warnings.append("Mục #\(r.spec.itemId) chung file dùng chung với mục khác: gộp lần lượt, đo lại sau mỗi lần gộp.") }
        return BatchPlan(rows: rows.sorted { $0.mergeOrder < $1.mergeOrder }, totalCalls: total, warnings: warnings)
    }

    /// Records the owner's decision for the whole batch: approved items may be measured, the others are explicitly not approved.
    /// An empty `approved` set approves none. Returns the ids approved.
    @discardableResult
    public static func recordApproval(plan: BatchPlan, approved: Set<Int64>, projectId: String, ledger: RoundLedger, batchId: String = UUID().uuidString) throws -> [Int64] {
        var out: [Int64] = []
        for row in plan.rows {
            let ok = approved.contains(row.spec.itemId)
            try ledger.setPlanMeta(projectId: projectId, itemId: row.spec.itemId, PlanMeta(
                estimatedCalls: row.spec.estimatedCalls, expectedFiles: row.spec.expectedFiles, ownSuites: row.spec.ownSuites,
                approvedForMeasurement: ok, order: row.mergeOrder, batchId: batchId
            ))
            if ok { out.append(row.spec.itemId) }
        }
        return out
    }
}
