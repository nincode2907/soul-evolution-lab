import Foundation

/// Which SoulCore script runs a suite file, and how it takes the code under test.
/// Read from `scripts/eval/` of soul-core on 21/11/2026: `base-suite.sh` and `goals-suite.sh` take `--worktree=<tree>`,
/// `intent-suite.sh` takes `--app=<tree>` and reads its time limit from `EVAL_MINUTES` / `EVAL_TIMEOUT`
/// (passing `--minutes=` to it makes `getopt` return an array: the 21/11 intent run lost 8 calls to exactly that).
public enum SuiteScript: String, Codable, Sendable, CaseIterable {
    case base = "scripts/eval/base-suite.sh"
    case intent = "scripts/eval/intent-suite.sh"
    case goals = "scripts/eval/goals-suite.sh"

    public var codeFlag: String { self == .intent ? "--app=" : "--worktree=" }

    /// Largest number of tasks in one script call. Between chunks the lab checks the owner's chat (new rule 21/11).
    public var chunkSize: Int { self == .goals ? 3 : 12 }

    /// Model calls one task is expected to cost when nothing has been measured yet.
    public var callsPerTaskGuess: Double { self == .goals ? 21 : 2.3 }

    /// Script flags that bound one chunk. `base`/`goals` accept `--cap`/`--minutes`; `intent` takes its limits from the environment.
    public func limits(taskCount: Int, repeatCount: Int) -> (flags: [String], env: [String: String], minutes: Int) {
        switch self {
        case .base:
            let minutes = max(10, Int((Double(taskCount) * 0.9).rounded(.up)))
            let cap = max(60, Int((Double(taskCount) * 3.5 / 10).rounded(.up)) * 10)
            return (["--cap=\(cap)", "--cap-max=\(cap)", "--minutes=\(minutes)"], [:], minutes * repeatCount)
        case .intent:
            let minutes = max(12, Int((Double(taskCount) * 1.2).rounded(.up)))
            return ([], ["EVAL_MINUTES": "\(minutes)", "EVAL_TIMEOUT": "\(minutes + 2)m"], (minutes + 2) * repeatCount)
        case .goals:
            let cap = max(60, taskCount * 45)
            let minutes = max(20, taskCount * 10)
            return (["--cap=\(cap)", "--minutes=\(minutes)"], [:], minutes + 8)
        }
    }
}

/// One suite file in `<repo>/eval/` that a script can run.
public struct SuiteInfo: Equatable, Sendable, Identifiable {
    /// The suite's own name (`suite` in the file, e.g. `capability-suite-v1`): what `result.json` carries.
    public let id: String
    public let file: String
    public let script: SuiteScript
    public let taskIds: [String]
    /// `status` as the file declares it: nil, `proposed` or `pending_owner_approval`.
    public let declaredStatus: String?
    public let criteriaChanges: [String]
    public let purpose: String
    public let created: String

    public var taskCount: Int { taskIds.count }
    /// A suite the owner has not approved yet. Its numbers are evidence for a round, not yet a standard.
    public var isProposed: Bool { declaredStatus != nil && declaredStatus != "approved" }
    public var statusLabel: String {
        switch declaredStatus {
        case nil, "approved": return "đang dùng làm chuẩn"
        case "proposed": return "đề xuất, chờ sếp duyệt"
        case "pending_owner_approval": return "chờ sếp duyệt"
        default: return declaredStatus ?? ""
        }
    }
    /// The `--suite=` flag. The default suite of `base-suite.sh` needs none.
    public var suiteFlag: String? {
        script == .goals || (script == .base && file == "base-suite-v1.json") ? nil : "--suite=/app/eval/\(file)"
    }
    public var label: String { id }
}

public enum SuiteRegistry {
    /// Reads every runnable suite of a project (files of `<repo>/eval/*.json` that name a suite and list tasks or cases).
    public static func load(repoPath: String) -> [SuiteInfo] {
        let dir = (repoPath as NSString).appendingPathComponent("eval")
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return [] }
        return files.filter { $0.hasSuffix(".json") }.sorted().compactMap { file in
            guard let data = FileManager.default.contents(atPath: (dir as NSString).appendingPathComponent(file)) else { return nil }
            return parse(data, file: file)
        }
    }

    public static func parse(_ data: Data, file: String) -> SuiteInfo? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = root["suite"] as? String else { return nil }
        let list = (root["tasks"] as? [[String: Any]]) ?? (root["cases"] as? [[String: Any]])
        guard let list, !list.isEmpty else { return nil }
        let script: SuiteScript = name.hasPrefix("intent-suite") ? .intent : (name.hasPrefix("goals-suite") ? .goals : .base)
        return SuiteInfo(
            id: name, file: file, script: script,
            taskIds: list.compactMap { $0["id"] as? String },
            declaredStatus: root["status"] as? String,
            criteriaChanges: (root["criteria_changes"] as? [String]) ?? [],
            purpose: String(((root["purpose"] as? String) ?? "").prefix(240)),
            created: (root["created"] as? String) ?? ""
        )
    }

    /// The full argument list of one script call for one chunk (without the script path and without the code flag).
    /// `model`: the model Soul answers with in this run (`--model=`, every script takes it); nil = the one in the project's `.env`.
    public static func chunkArguments(suite: SuiteInfo, taskIds: [String], allTaskCount: Int, repeatCount: Int, model: String? = nil, judgeModel: String? = nil) -> (args: [String], env: [String: String], minutes: Int) {
        var args: [String] = []
        if let model, !model.isEmpty { args.append("--model=\(model)") }
        if let f = suite.suiteFlag { args.append(f) }
        if taskIds.count < suite.taskCount { args.append("--only=\(taskIds.joined(separator: ","))") }
        if repeatCount > 1 { args.append("--repeat=\(repeatCount)") }
        // The judge (a model other than Soul's) only scores rubric items, never the pass/fail; on only when asked for.
        if let judgeModel, !judgeModel.isEmpty { args += ["--judge=on", "--judge-model=\(judgeModel)"] } else { args.append("--judge=off") }
        let limits = suite.script.limits(taskCount: taskIds.count, repeatCount: repeatCount)
        args += limits.flags
        return (args, limits.env, limits.minutes)
    }

    public static func chunks(of ids: [String], size: Int) -> [[String]] {
        guard size > 0 else { return [ids] }
        return stride(from: 0, to: ids.count, by: size).map { Array(ids[$0..<min($0 + size, ids.count)]) }
    }
}

// MARK: - What a suite costs, from what was stored

public struct SuiteCostEstimate: Equatable, Sendable {
    public let suite: String
    public let callsPerRun: Int
    public let basis: String  // «đã đo (n lượt lưu)» or «ước lượng, chưa có số đo»

    public var isMeasured: Bool { basis.hasPrefix("đã đo") }
}

public enum SuiteCost {
    /// Median model calls per full run of each suite, from stored `result.json` files (finished, unrestricted runs only).
    public static func stored(evalRoot: String) -> [String: (calls: [Int], tasks: [Int])] {
        var out: [String: (calls: [Int], tasks: [Int])] = [:]
        let fm = FileManager.default
        guard let walker = fm.enumerator(atPath: evalRoot) else { return out }
        for case let rel as String in walker where rel.hasSuffix("result.json") {
            let full = (evalRoot as NSString).appendingPathComponent(rel)
            guard let data = fm.contents(atPath: full), let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (root["completed"] as? Bool) == true, let name = root["suite"] as? String,
                  let runs = root["runs"] as? [[String: Any]] else { continue }
            for run in runs {
                guard let s = run["summary"] as? [String: Any] else { continue }
                let calls = EvalResultParser.int(s["calls_model"]) + EvalResultParser.int(s["calls_judge"])
                let total = EvalResultParser.int(s["total"])
                // Subsets (a 1-task smoke run) say nothing about the cost of the whole suite.
                if calls > 0 && total > 0 { out[name, default: ([], [])].calls.append(calls); out[name, default: ([], [])].tasks.append(total) }
            }
        }
        return out
    }

    public static func estimate(suite: SuiteInfo, taskCount: Int? = nil, stored: [String: (calls: [Int], tasks: [Int])]) -> SuiteCostEstimate {
        let n = taskCount ?? suite.taskCount
        if let s = stored[suite.id] {
            // Calls per task over runs, applied to the number of tasks asked for.
            let perTask = zip(s.calls, s.tasks).map { Double($0) / Double($1) }.sorted()
            if !perTask.isEmpty {
                let median = perTask[perTask.count / 2]
                return SuiteCostEstimate(suite: suite.id, callsPerRun: Int((median * Double(n)).rounded(.up)), basis: "đã đo (\(perTask.count) lượt lưu)")
            }
        }
        return SuiteCostEstimate(suite: suite.id, callsPerRun: Int((suite.script.callsPerTaskGuess * Double(n)).rounded(.up)), basis: "ước lượng, chưa có số đo")
    }
}
