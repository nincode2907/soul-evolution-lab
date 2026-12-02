import Foundation

// MARK: - Plan

/// What the owner asks to measure: a suite, optionally a subset of its tasks, and how many repeats.
public struct SuiteRequest: Codable, Equatable, Sendable {
    public var suiteId: String
    public var taskIds: [String]?
    public var repeatCount: Int

    public init(suiteId: String, taskIds: [String]? = nil, repeatCount: Int = 1) {
        self.suiteId = suiteId
        self.taskIds = taskIds
        self.repeatCount = max(1, repeatCount)
    }
}

/// One script call. A suite longer than the script's chunk size is split so the owner's chat is checked between chunks.
public struct MeasurementChunk: Codable, Equatable, Sendable, Identifiable {
    public var index: Int
    public var suiteId: String
    public var taskIds: [String]
    public var repeatCount: Int
    public var estimatedCalls: Int
    public var minutes: Int
    public var id: String { "\(suiteId)#\(index)" }
}

public struct MeasurementPlan: Codable, Equatable, Sendable {
    public var projectId: String
    public var itemId: Int64
    public var phase: String                 // before | after
    public var commit: String                // code under test
    public var requests: [SuiteRequest]
    public var chunks: [MeasurementChunk]
    public var estimatedCalls: Int
    public var ownerIdleSeconds: Int
    /// Set by the owner when the read-only database cannot show his last chat turn and he states he is not chatting.
    public var allowUnknownOwnerActivity: Bool
    /// Model Soul answers with in this measurement (`--model=`); nil = the model in the project's `.env`.
    public var soulModel: String?
    /// Model that scores the rubric (`--judge-model=`); nil = no judge.
    public var judgeModel: String?

    /// Same plan, same hash: what a permit is bound to. Excludes nothing but the clock (the plan has none).
    public var planHash: String {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return LabPaths.sha256Hex((try? e.encode(self)) ?? Data())
    }
}

/// Proof that the owner pressed the confirmation for exactly this plan. Single use.
public struct MeasurementPermit: Equatable, Sendable {
    public let planHash: String
    public let nonce: String
    public var key: String { "\(planHash):\(nonce)" }
}

/// Model calls already spent on measurements and the plan's estimate. Shown to the owner; there is no cap (owner 01/12/2026):
/// the owner watches the cost and presses «Tạm dừng vòng» to stop.
public struct MeasurementSpend: Equatable, Sendable {
    public let itemSpent: Int
    public let daySpent: Int
    public let planned: Int

    public var message: String {
        "Kế hoạch dùng khoảng \(planned) lần gọi · mục đã đo \(itemSpent) · hôm nay \(daySpent)"
    }
}

public enum MeasurementError: Error, LocalizedError {
    case noPermit
    case unknownSuite(String)
    case badTasks(String)
    case noWorktree
    case stopped
    case ownerActivityUnknown(String)
    case waitTimedOut(String)
    case chunkFailed(String)
    case codeMoved(String)
    case testsNeedQuiet(String)

    public var errorDescription: String? {
        switch self {
        case .noPermit: return "Không có xác nhận của sếp cho đúng kế hoạch đo này. Lab không chạy lượt đo nào khi chưa có xác nhận."
        case .unknownSuite(let s): return "Không tìm thấy bộ đo `\(s)` trong eval/ của dự án."
        case .badTasks(let m): return "Mã ca không có trong bộ: \(m)"
        case .noWorktree: return "Mục chưa có worktree để đo «sau»."
        case .stopped: return "Lab đang ở trạng thái DỪNG (tệp STOP)."
        case .ownerActivityUnknown(let m): return "Không đọc được lượt chat gần nhất của sếp (\(m)). Chưa đo; hoặc cấu hình tài khoản chỉ đọc, hoặc xác nhận «sếp không chat lúc này» khi bấm đo."
        case .waitTimedOut(let m): return "Chờ quá lâu: \(m)"
        case .chunkFailed(let m): return m
        case .codeMoved(let m): return "Mã đang đo đã đổi giữa chừng (\(m)); số đo không lưu."
        case .testsNeedQuiet(let m): return m
        }
    }
}

public enum MeasurementProgress: Equatable, Sendable {
    case waitingQueue(chunk: String)
    case waitingOwner(chunk: String, waitSeconds: Int)
    case unknownOwner(String)
    case running(chunk: String, number: Int, of: Int)
    case chunkDone(chunk: String, calls: Int)
    case retryingUnmeasured(tasks: [String])
    case finished
}

public enum MeasurementPlanner {
    /// Builds the plan and its chunks. Does not start anything and does not touch the database.
    public static func makePlan(
        project: Project, item: ImprovementItem, phase: String, commit: String,
        requests: [SuiteRequest], suites: [SuiteInfo], ownerIdleSeconds: Int = 600,
        stored: [String: (calls: [Int], tasks: [Int])] = [:], allowUnknownOwnerActivity: Bool = false, soulModel: String? = nil, judgeModel: String? = nil
    ) throws -> MeasurementPlan {
        var chunks: [MeasurementChunk] = []
        var total = 0
        for req in requests {
            guard let suite = suites.first(where: { $0.id == req.suiteId }) else { throw MeasurementError.unknownSuite(req.suiteId) }
            let ids = req.taskIds ?? suite.taskIds
            let unknown = ids.filter { !suite.taskIds.contains($0) }
            guard unknown.isEmpty, !ids.isEmpty else { throw MeasurementError.badTasks(unknown.joined(separator: ", ")) }
            for (i, part) in SuiteRegistry.chunks(of: ids, size: suite.script.chunkSize).enumerated() {
                let est = SuiteCost.estimate(suite: suite, taskCount: part.count, stored: stored).callsPerRun * req.repeatCount
                let limits = SuiteRegistry.chunkArguments(suite: suite, taskIds: part, allTaskCount: suite.taskCount, repeatCount: req.repeatCount)
                chunks.append(MeasurementChunk(index: i, suiteId: suite.id, taskIds: part, repeatCount: req.repeatCount, estimatedCalls: est, minutes: limits.minutes))
                total += est
            }
        }
        return MeasurementPlan(
            projectId: project.id, itemId: item.id, phase: phase, commit: commit, requests: requests, chunks: chunks,
            estimatedCalls: total, ownerIdleSeconds: ownerIdleSeconds, allowUnknownOwnerActivity: allowUnknownOwnerActivity,
            soulModel: soulModel, judgeModel: judgeModel
        )
    }

    public static func spend(plan: MeasurementPlan, ledger: RoundLedger, now: Date = Date()) -> MeasurementSpend {
        MeasurementSpend(
            itemSpent: ledger.callsSpent(projectId: plan.projectId, itemId: plan.itemId),
            daySpent: ledger.callsSpentToday(projectId: plan.projectId, date: now), planned: plan.estimatedCalls
        )
    }

    /// The exact command lines the plan would run, for the confirmation screen and for dry runs. Starts nothing.
    public static func commandLines(plan: MeasurementPlan, suites: [SuiteInfo], codePath: String?) -> [String] {
        plan.chunks.compactMap { chunk in
            guard let suite = suites.first(where: { $0.id == chunk.suiteId }) else { return nil }
            let a = SuiteRegistry.chunkArguments(suite: suite, taskIds: chunk.taskIds, allTaskCount: suite.taskCount, repeatCount: chunk.repeatCount, model: plan.soulModel, judgeModel: plan.judgeModel)
            var parts = ["bash", suite.script.rawValue] + a.args
            if plan.phase == "after", let codePath { parts.append("\(suite.script.codeFlag)\(codePath)") }
            let env = a.env.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
            return (env + parts).joined(separator: " ")
        }
    }

    /// Records the owner's confirmation. The only way to get a permit; the runner refuses to start without one.
    public static func confirm(plan: MeasurementPlan, ledger: RoundLedger, actor: String = "owner") throws -> MeasurementPermit {
        let permit = MeasurementPermit(planHash: plan.planHash, nonce: UUID().uuidString)
        let payload = ["by": actor, "item": "\(plan.itemId)", "phase": plan.phase, "estimated_calls": "\(plan.estimatedCalls)", "chunks": "\(plan.chunks.count)"]
        let data = try JSONEncoder().encode(payload)
        try ledger.db.appendRecord(projectId: plan.projectId, itemId: plan.itemId, kind: "permit", key: permit.key, payloadJSON: String(data: data, encoding: .utf8) ?? "{}")
        return permit
    }
}

// MARK: - Execution

public protocol MeasurementExecutor: Sendable {
    func run(arguments: [String], cwd: String, env: [String: String], timeoutSeconds: Double, liveLog: URL?) throws -> CommandOutput
}

/// Runs the real scripts: `bash <repo>/scripts/eval/<script> …`.
public struct ProcessMeasurementExecutor: MeasurementExecutor {
    public init() {}
    public func run(arguments: [String], cwd: String, env: [String: String], timeoutSeconds: Double, liveLog: URL?) throws -> CommandOutput {
        try ProcessRunner.run(executable: "/usr/bin/env", arguments: ["bash"] + arguments, cwd: cwd, extraEnv: env, timeoutSeconds: timeoutSeconds, liveLogURL: liveLog)
    }
}

public final class MeasurementRunner: @unchecked Sendable {
    public let paths: LabPaths
    public let db: LabDatabase
    public let ledger: RoundLedger
    public let executor: MeasurementExecutor
    public let probe: OwnerActivityProbe
    public let config: RoundConfig
    private let sleep: @Sendable (Double) -> Void
    private let queueBusy: @Sendable (String) -> Bool
    private let pollSeconds: Double
    private let maxWaitSeconds: Double

    public init(
        paths: LabPaths, db: LabDatabase, config: RoundConfig, probe: OwnerActivityProbe,
        executor: MeasurementExecutor = ProcessMeasurementExecutor(),
        sleep: @escaping @Sendable (Double) -> Void = { Thread.sleep(forTimeInterval: $0) },
        queueBusy: @escaping @Sendable (String) -> Bool = { EvalQueue.isBusy(repoPath: $0) },
        pollSeconds: Double = 30, maxWaitSeconds: Double = 8 * 3600
    ) {
        self.paths = paths
        self.db = db
        self.ledger = RoundLedger(db: db)
        self.executor = executor
        self.probe = probe
        self.config = config
        self.sleep = sleep
        self.queueBusy = queueBusy
        self.pollSeconds = pollSeconds
        self.maxWaitSeconds = maxWaitSeconds
    }

    /// Runs every chunk of a confirmed plan, one at a time, and stores one measurement per requested suite.
    /// Chunks already finished for this exact plan (same hash) are reused, so a plan that stopped halfway resumes instead of paying twice.
    public func execute(
        project: Project, item: ImprovementItem, plan: MeasurementPlan, permit: MeasurementPermit, suites: [SuiteInfo],
        planMeta: PlanMeta? = nil,
        onProgress: (@Sendable (MeasurementProgress) -> Void)? = nil,
        onLogPathReady: (@Sendable (String) -> Void)? = nil
    ) throws -> [BaseSuiteRun] {
        guard permit.planHash == plan.planHash, try db.consumeRecord(kind: "permit", key: permit.key) else { throw MeasurementError.noPermit }
        if paths.isStopped { throw MeasurementError.stopped }
        try paths.ensureDirectories()

        var codePath: String?
        if plan.phase == "after" {
            guard let wt = item.worktreePath, FileManager.default.fileExists(atPath: wt) else { throw MeasurementError.noWorktree }
            codePath = wt
        }
        let codeRoot = codePath ?? project.repoPath
        func head() -> String { GitInspector.headCommit(repoPath: codeRoot) ?? "-" }
        let startHead = head()
        if plan.commit != "-", !startHead.isEmpty, startHead != "-", !(plan.commit.hasPrefix(startHead) || startHead.hasPrefix(plan.commit)) {
            throw MeasurementError.codeMoved("kế hoạch dựng ở \(plan.commit), mã nay ở \(startHead)")
        }

        var results: [String: RunDetail] = [:]
        var order: [String] = []
        var number = 0
        let all = plan.chunks

        func runChunk(_ chunk: MeasurementChunk, suite: SuiteInfo, retry: Bool) throws -> RunDetail {
            let resumeKey = "\(plan.planHash)|\(chunk.id)\(retry ? "|retry" : "")"
            if let stored = try db.records(kind: "chunk", itemId: item.id).last(where: { $0.key == resumeKey }),
               let d = try? JSONDecoder().decode(RunDetail.self, from: Data(stored.payloadJSON.utf8)) {
                return d
            }
            if paths.isStopped { throw MeasurementError.stopped }
            try waitUntilQuiet(chunk: chunk, plan: plan, repoPath: project.repoPath, onProgress: onProgress)
            onProgress?(.running(chunk: chunk.id, number: number, of: all.count))

            let a = SuiteRegistry.chunkArguments(suite: suite, taskIds: chunk.taskIds, allTaskCount: suite.taskCount, repeatCount: chunk.repeatCount, model: plan.soulModel, judgeModel: plan.judgeModel)
            var args = [(project.repoPath as NSString).appendingPathComponent(suite.script.rawValue)] + a.args
            if let codePath { args.append("\(suite.script.codeFlag)\(codePath)") }
            var env = a.env
            env["SOUL_EVAL_WAIT_MIN"] = "30"   // the lab already waited for the slot; a short wait only covers a race
            let log = paths.logsDir.appendingPathComponent("suite-\(suite.id)-\(project.id)-item\(item.id)-\(plan.phase)-\(chunk.index)-\(Int(Date().timeIntervalSince1970)).log")
            onLogPathReady?(log.path)

            let out = try executor.run(arguments: args, cwd: project.repoPath, env: env, timeoutSeconds: Double((30 + a.minutes + 3) * 60), liveLog: log)
            guard let path = BaseSuiteComparator.extractResultPath(fromStdout: out.stdout),
                  let data = FileManager.default.contents(atPath: path),
                  var detail = EvalResultParser.parse(data, resultPath: path) else {
                try? ledger.addBudget(projectId: plan.projectId, itemId: item.id, suite: suite.id, phase: plan.phase, calls: chunk.estimatedCalls / 2, source: "partial", date: Date())
                throw MeasurementError.chunkFailed("Không đọc được result.json của \(chunk.id) (exit \(out.exitCode)). Xem log: \(log.path)")
            }
            try ledger.addBudget(projectId: plan.projectId, itemId: item.id, suite: suite.id, phase: plan.phase, calls: detail.totalCalls, source: "chunk", date: Date())
            guard detail.finished else {
                throw MeasurementError.chunkFailed("Lượt đo \(chunk.id) bị cắt giữa chừng (chạm trần lời gọi hoặc thời gian). Không lưu số đo. Xem log: \(log.path)")
            }
            if detail.suiteName.isEmpty { detail.suiteName = suite.id }
            AnswerHistory.archive(resultPath: path, paths: paths, projectId: plan.projectId, item: item, phase: plan.phase, commit: head())
            let payload = String(data: try JSONEncoder().encode(detail), encoding: .utf8) ?? "{}"
            try db.appendRecord(projectId: plan.projectId, itemId: item.id, kind: "chunk", key: resumeKey, payloadJSON: payload)
            onProgress?(.chunkDone(chunk: chunk.id, calls: detail.totalCalls))
            return detail
        }

        for chunk in all {
            guard let suite = suites.first(where: { $0.id == chunk.suiteId }) else { throw MeasurementError.unknownSuite(chunk.suiteId) }
            number += 1
            let d = try runChunk(chunk, suite: suite, retry: false)
            if results[suite.id] == nil { results[suite.id] = d; order.append(suite.id) } else { results[suite.id]?.merge(d) }
        }

        // Tasks the script did not measure (provider error, cap) get ONE more try; whatever stays unmeasured is shown as such.
        for suiteId in order {
            guard let suite = suites.first(where: { $0.id == suiteId }), let current = results[suiteId] else { continue }
            let missing = current.taskOrder.filter { current.trials[$0]?.isMeasured == false }
            guard !missing.isEmpty else { continue }
            onProgress?(.retryingUnmeasured(tasks: missing))
            let repeatCount = plan.requests.first { $0.suiteId == suiteId }?.repeatCount ?? 1
            let est = SuiteCost.estimate(suite: suite, taskCount: missing.count, stored: [:]).callsPerRun * repeatCount
            let retry = MeasurementChunk(index: 900, suiteId: suiteId, taskIds: missing, repeatCount: repeatCount, estimatedCalls: est, minutes: 10)
            if let d = try? runChunk(retry, suite: suite, retry: true) {
                var merged = current
                // Replace the unmeasured outcomes by the retry's, keeping the paths of both files.
                for id in missing { merged.trials[id] = d.trials[id] ?? merged.trials[id] }
                merged.modelCalls += d.modelCalls
                merged.judgeCalls += d.judgeCalls
                merged.tokens += d.tokens
                merged.resultPaths += d.resultPaths
                results[suiteId] = merged
            }
        }

        let endHead = head()
        if startHead != "-", endHead != "-", startHead != endHead { throw MeasurementError.codeMoved("\(startHead) → \(endHead)") }

        var saved: [BaseSuiteRun] = []
        for suiteId in order {
            guard let detail = results[suiteId] else { continue }
            let run = BaseSuiteComparator.run(from: detail, phase: plan.phase, commit: startHead == "-" ? plan.commit : startHead, resultPath: detail.resultPaths.first ?? "", suite: suiteId)
            try db.saveMeasurement(projectId: project.id, itemId: item.id, run: run)
            saved.append(run)
        }
        onProgress?(.finished)
        return saved
    }

    /// Blocks until the measurement slot is free AND the owner has been quiet long enough. Never starts on «unknown» unless the owner said so.
    private func waitUntilQuiet(chunk: MeasurementChunk, plan: MeasurementPlan, repoPath: String, onProgress: (@Sendable (MeasurementProgress) -> Void)?) throws {
        var waited: Double = 0
        while true {
            if paths.isStopped { throw MeasurementError.stopped }
            if waited > maxWaitSeconds { throw MeasurementError.waitTimedOut("\(chunk.id) vẫn chưa tới lượt hoặc sếp vẫn đang chat sau \(Int(maxWaitSeconds / 60)) phút") }
            if queueBusy(repoPath) {
                onProgress?(.waitingQueue(chunk: chunk.id))
                sleep(pollSeconds); waited += pollSeconds
                continue
            }
            switch OwnerFirst.evaluate(probe: probe, requiredIdleSeconds: plan.ownerIdleSeconds) {
            case .idle:
                return
            case .busy(let wait):
                onProgress?(.waitingOwner(chunk: chunk.id, waitSeconds: wait))
                sleep(min(pollSeconds, Double(max(wait, 5)))); waited += min(pollSeconds, Double(max(wait, 5)))
            case .unknown(let reason):
                if plan.allowUnknownOwnerActivity { return }
                onProgress?(.unknownOwner(reason))
                throw MeasurementError.ownerActivityUnknown(reason)
            }
        }
    }
}
