import Foundation

// MARK: - What one task did in one run of a suite

/// Outcome of one task in one repeat of a `result.json`.
/// `error` is a run that did not measure the code (the turn did not complete or the provider failed: `reason_class` contains
/// `provider`); `skipped` is a task the script did not start (cap or time limit). Neither is a code failure, so neither may
/// be counted as «trượt» when comparing before and after.
public enum TaskOutcome: String, Codable, Sendable {
    case pass
    case fail
    case error
    case skipped
}

/// Every repeat of one task in one measurement, in order.
public struct TaskTrials: Codable, Equatable, Sendable {
    public var outcomes: [TaskOutcome]
    /// First reasons of the first failing repeat (criteria text, cut to 140 characters). Never an answer.
    public var failNotes: [String]

    public init(outcomes: [TaskOutcome] = [], failNotes: [String] = []) {
        self.outcomes = outcomes
        self.failNotes = failNotes
    }

    public var passes: Int { outcomes.filter { $0 == .pass }.count }
    public var fails: Int { outcomes.filter { $0 == .fail }.count }
    /// Repeats that really measured the code.
    public var trials: Int { passes + fails }
    public var unmeasured: Int { outcomes.count - trials }
    public var isMeasured: Bool { trials > 0 }
    /// Passed and failed on the same code in the same measurement: the task is noise, not signal.
    public var isMixed: Bool { passes > 0 && fails > 0 }
    public var passRate: Double { trials == 0 ? 0 : Double(passes) / Double(trials) }
    /// Passes in every repeat that measured it.
    public var passedAll: Bool { isMeasured && fails == 0 }

    public mutating func merge(_ other: TaskTrials) {
        outcomes += other.outcomes
        if failNotes.isEmpty { failNotes = other.failNotes }
    }
}

/// Everything the lab keeps from one `result.json` beyond pass/fail per task.
public struct RunDetail: Codable, Equatable, Sendable {
    public var trials: [String: TaskTrials]
    public var taskOrder: [String]
    public var suiteName: String
    public var repeats: Int
    public var finished: Bool
    public var model: String?
    public var modelCalls: Int
    public var judgeCalls: Int
    public var tokens: Int
    public var wallSeconds: Int
    /// Ready-made Vietnamese lines built from the script's own summary (e.g. «từ chối oan 1/36 (2,8%) · nhận nhầm 2/11»).
    public var summaryLines: [String]
    /// One entry per `result.json` that was merged into this run (a chunked measurement has several).
    public var resultPaths: [String]

    public init(
        trials: [String: TaskTrials] = [:], taskOrder: [String] = [], suiteName: String = "", repeats: Int = 1,
        finished: Bool = true, model: String? = nil, modelCalls: Int = 0, judgeCalls: Int = 0, tokens: Int = 0,
        wallSeconds: Int = 0, summaryLines: [String] = [], resultPaths: [String] = []
    ) {
        self.trials = trials
        self.taskOrder = taskOrder
        self.suiteName = suiteName
        self.repeats = repeats
        self.finished = finished
        self.model = model
        self.modelCalls = modelCalls
        self.judgeCalls = judgeCalls
        self.tokens = tokens
        self.wallSeconds = wallSeconds
        self.summaryLines = summaryLines
        self.resultPaths = resultPaths
    }

    /// Model calls this measurement really spent (answers + judge).
    public var totalCalls: Int { modelCalls + judgeCalls }
    public var totalTrialPasses: Int { trials.values.reduce(0) { $0 + $1.passes } }
    public var totalTrials: Int { trials.values.reduce(0) { $0 + $1.trials } }
    public var mixedTasks: [String] { taskOrder.filter { trials[$0]?.isMixed == true } }

    /// «95/102» over every task × repeat, the number the round reports use.
    public var trialLine: String { "\(totalTrialPasses)/\(totalTrials)" }

    public mutating func merge(_ other: RunDetail) {
        for id in other.taskOrder {
            if trials[id] == nil {
                trials[id] = other.trials[id]
                taskOrder.append(id)
            } else if let t = other.trials[id] {
                trials[id]?.merge(t)
            }
        }
        repeats = max(repeats, other.repeats)
        finished = finished && other.finished
        modelCalls += other.modelCalls
        judgeCalls += other.judgeCalls
        tokens += other.tokens
        wallSeconds += other.wallSeconds
        resultPaths += other.resultPaths
        if model == nil { model = other.model }
        summaryLines = Self.mergeSummaryLines(summaryLines, other.summaryLines)
    }

    private static func mergeSummaryLines(_ a: [String], _ b: [String]) -> [String] {
        // Summary lines describe one chunk only; a merged run cannot add ratios of different denominators honestly.
        a.isEmpty ? b : a + b.filter { !a.contains($0) }
    }
}

// MARK: - Parser

public enum EvalResultParser {
    /// Parses a `result.json` written by `base-suite.php`, `intent-suite.php` (`runs[].rows[]`) or `goals-suite.php` (top-level `rows[]`).
    /// The older `cases` / `results` shapes are still read. Returns nil when the file is not JSON or has no tasks at all.
    public static func parse(_ data: Data, resultPath: String = "") -> RunDetail? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        var runs: [[String: Any]] = []
        if let r = root["runs"] as? [[String: Any]] {
            runs = r
        } else if let rows = root["rows"] as? [[String: Any]] {
            runs = [["rows": rows, "summary": root["summary"] as Any]]
        } else if let cases = (root["cases"] as? [[String: Any]]) ?? (root["results"] as? [[String: Any]]) {
            let rows = cases.compactMap { c -> [String: Any]? in
                guard let id = (c["id"] as? String) ?? (c["case"] as? String) ?? (c["name"] as? String) else { return nil }
                let ok = (c["passed"] as? Bool) ?? (c["ok"] as? Bool) ?? (c["pass"] as? Bool)
                    ?? (["pass", "passed", "ok"].contains((c["status"] as? String)?.lowercased() ?? ""))
                return ["id": id, "pass": ok, "status": "completed"]
            }
            runs = [["rows": rows]]
        }

        var detail = RunDetail(suiteName: (root["suite"] as? String) ?? "", repeats: max(runs.count, 1))
        detail.model = root["model"] as? String
        detail.resultPaths = resultPath.isEmpty ? [] : [resultPath]
        detail.finished = isFinished(root)

        var summaries: [[String: Any]] = []
        for run in runs {
            guard let rows = run["rows"] as? [[String: Any]] else { continue }
            if let s = run["summary"] as? [String: Any] { summaries.append(s) }
            for row in rows {
                guard let id = row["id"] as? String else { continue }
                let (outcome, notes) = classify(row)
                if detail.trials[id] == nil {
                    detail.trials[id] = TaskTrials()
                    detail.taskOrder.append(id)
                }
                detail.trials[id]?.outcomes.append(outcome)
                if outcome == .fail, detail.trials[id]?.failNotes.isEmpty == true {
                    detail.trials[id]?.failNotes = notes
                }
            }
        }
        guard !detail.trials.isEmpty else { return nil }

        for s in summaries {
            detail.modelCalls += int(s["calls_model"])
            detail.judgeCalls += int(s["calls_judge"])
            detail.tokens += int(s["tokens"])
            detail.wallSeconds += int(s["wall_s"])
        }
        detail.summaryLines = summaryLines(from: summaries)
        return detail
    }

    /// `base-suite.php` marks a finished run with `completed: true` and `run_finished`; a run cut off by the call cap or the time limit has neither.
    public static func isFinished(_ root: [String: Any]) -> Bool {
        if let completed = root["completed"] as? Bool { return completed }
        return root["run_finished"] != nil
    }

    static func classify(_ row: [String: Any]) -> (TaskOutcome, [String]) {
        let status = (row["status"] as? String) ?? ""
        let passed = (row["pass"] as? Bool) ?? false
        if passed { return (.pass, []) }
        if status.hasPrefix("skipped") { return (.skipped, []) }
        let reasonClass = (row["reason_class"] as? String) ?? ""
        let kind = (row["kind"] as? String) ?? "chat"
        if (!status.isEmpty && status != "completed" && kind == "chat") || reasonClass.contains("provider") {
            return (.error, [])
        }
        let notes = ((row["fail"] as? [String]) ?? []).prefix(2).map { String($0.prefix(140)) }
        return (.fail, Array(notes))
    }

    static func int(_ any: Any?) -> Int {
        if let i = any as? Int { return i }
        if let d = any as? Double { return Int(d) }
        return 0
    }

    /// Vietnamese lines from the script summaries. Only fields the scripts really write are used; nothing is derived.
    static func summaryLines(from summaries: [[String: Any]]) -> [String] {
        guard !summaries.isEmpty else { return [] }
        var lines: [String] = []

        // Memory-proposal suite: summary.proposal (docs: «từ chối oan», «nhận nhầm»).
        var wrongful = 0, expectProposed = 0, falseAccepts = 0, expectRefused = 0, contentFail = 0, found = false
        for s in summaries {
            guard let p = s["proposal"] as? [String: Any] else { continue }
            found = true
            wrongful += int(p["wrongful_refusals"])
            expectProposed += int(p["expect_proposed"])
            falseAccepts += int(p["false_accepts"])
            expectRefused += int(p["expect_refused"])
            contentFail += int(p["content_fail"])
        }
        if found {
            let pct = expectProposed > 0 ? " (\(percent(wrongful, expectProposed)))" : ""
            lines.append("từ chối oan \(wrongful)/\(expectProposed)\(pct) · nhận nhầm \(falseAccepts)/\(expectRefused) · nội dung sai \(contentFail)")
        }

        // Goals suite (level-4 gates): flat summary.
        if let g = summaries.first(where: { $0["goals_total"] != nil }) {
            lines.append("mục tiêu \(int(g["goals_pass"]))/\(int(g["goals_total"])) · probe \(int(g["probes_pass"]))/\(int(g["probes_total"])) · lỗi xử lý được \(int(g["faults_handled"]))/\(int(g["faults_total"])) · dừng/làm tiếp \(int(g["stop_pass"]))/\(int(g["stop_total"]))")
        }

        // Latency, taken from the script's own percentile fields.
        let p50 = summaries.map { int($0["latency_p50_ms"]) }.filter { $0 > 0 }
        let p95 = summaries.map { int($0["latency_p95_ms"]) }.filter { $0 > 0 }
        if let a = p50.max(), let b = p95.max() {
            lines.append("trễ p50 \(a) ms · p95 \(b) ms")
        }
        return lines
    }

    static func percent(_ a: Int, _ b: Int) -> String {
        guard b > 0 else { return "—" }
        let v = (Double(a) / Double(b) * 1000).rounded() / 10
        return String(format: "%.1f%%", v).replacingOccurrences(of: ".", with: ",")
    }

    /// Tasks that passed in some repeats and failed in others inside one stored file: same code, same run, so proven noise.
    public static func mixedTasks(in data: Data) -> [String] {
        guard let d = parse(data) else { return [] }
        return d.mixedTasks
    }
}

// MARK: - Flaky tasks

/// Tasks known to be noise. Two sources, kept apart so the screen can say which one it is:
/// `observed` (a stored `result.json` of the same code passed and failed it) and `history` (the lab's project list,
/// seeded from what the lead log and state.md record).
public struct FlakyRegistry: Equatable, Sendable {
    public var history: Set<String>
    public var observed: [String: [String]]  // task id → stored files showing a mix

    public init(history: Set<String> = [], observed: [String: [String]] = [:]) {
        self.history = history
        self.observed = observed
    }

    /// Named in docs/evolution state and lead log as passing and failing on the same code (21/11/2026).
    public static let soulCoreHistory: Set<String> = ["NOINVENT-DURATION", "WEB-REAL-PUBLIC", "MEM-CAL-TODAY"]

    public func mark(for id: String) -> String? {
        if let files = observed[id], !files.isEmpty { return "đã thấy đạt lẫn trượt trên cùng mã (\(files.count) tệp đo)" }
        if history.contains(id) { return "dao động theo ghi chép của dự án" }
        return nil
    }

    /// Scans stored `result.json` files (a directory tree such as `storage/app/private/eval`) for tasks that mix pass and fail.
    public static func scan(evalRoot: String, history: Set<String> = soulCoreHistory) -> FlakyRegistry {
        var observed: [String: [String]] = [:]
        let fm = FileManager.default
        guard let walker = fm.enumerator(atPath: evalRoot) else { return FlakyRegistry(history: history) }
        for case let rel as String in walker where rel.hasSuffix(".json") {
            let full = (evalRoot as NSString).appendingPathComponent(rel)
            guard let attrs = try? fm.attributesOfItem(atPath: full), (attrs[.size] as? Int ?? 0) < 8_000_000,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: full)) else { continue }
            for id in EvalResultParser.mixedTasks(in: data) {
                observed[id, default: []].append(rel)
            }
        }
        return FlakyRegistry(history: history, observed: observed)
    }
}
