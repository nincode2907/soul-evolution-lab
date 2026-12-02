import Foundation

// MARK: - Projects

public enum DataPolicy: String, Codable, CaseIterable, Sendable, Identifiable {
    case askFirst = "ask_first"
    case allowAll = "allow_all"
    case allowClaudeOnly = "allow_claude"
    case allowAgyOnly = "allow_agy"
    case denyAll = "deny_all"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .askFirst: return "Hỏi trước lần đầu (mặc định)"
        case .allowAll: return "Cho phép mọi model (Claude, Gemini, Codex)"
        case .allowClaudeOnly: return "Chỉ Claude"
        case .allowAgyOnly: return "Chỉ agy (Gemini)"
        case .denyAll: return "Cấm gửi mã ra model (deny_all)"
        }
    }
}

public struct Project: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var repoPath: String
    public var defaultBranch: String
    public var rulesFiles: [String]
    public var verifyCommands: [String: String]
    public var priority: Int
    public var plugins: [String]
    public var dataPolicy: DataPolicy
    public var enabled: Bool
    public let createdAt: String

    public var hasEvolutionPlugin: Bool {
        plugins.contains("evolution")
    }

    public init(
        id: String,
        name: String,
        repoPath: String,
        defaultBranch: String = "main",
        rulesFiles: [String] = [],
        verifyCommands: [String: String] = [:],
        priority: Int = 1,
        plugins: [String] = [],
        dataPolicy: DataPolicy = .askFirst,
        enabled: Bool = true,
        createdAt: String = ISO8601DateFormatter().string(from: Date())
    ) {
        self.id = id
        self.name = name
        self.repoPath = repoPath
        self.defaultBranch = defaultBranch
        self.rulesFiles = rulesFiles
        self.verifyCommands = verifyCommands
        self.priority = priority
        self.plugins = plugins
        self.dataPolicy = dataPolicy
        self.enabled = enabled
        self.createdAt = createdAt
    }
}

public enum ProjectLight: String, Sendable {
    case waitingOwner
    case failed
    case running
    case idle
}

// MARK: - Improvement Items & State Machine

public enum ItemKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case fix
    case capability
    case data
    case eval
    case doc

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .fix: return "Sửa lỗi"
        case .capability: return "Năng lực"
        case .data: return "Dữ liệu"
        case .eval: return "Đánh giá"
        case .doc: return "Tài liệu"
        }
    }
}

public enum ItemState: String, Codable, CaseIterable, Sendable, Identifiable {
    case draft
    case planning
    case planReady = "plan_ready"
    case planApproved = "plan_approved"
    case working
    case measuring
    case resultReady = "result_ready"
    case merged
    case discarded
    case pausedLimit = "paused_limit"
    case cancelled
    case failed

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .draft: return "Nháp"
        case .planning: return "Đang lập kế hoạch"
        case .planReady: return "Chờ sếp duyệt KH"
        case .planApproved: return "Đã duyệt KH"
        case .working: return "Đang làm"
        case .measuring: return "Đang đo"
        case .resultReady: return "Chờ sếp duyệt KQ"
        case .merged: return "Đã gộp"
        case .discarded: return "Đã bỏ"
        case .pausedLimit: return "Tạm dừng (hạn mức)"
        case .cancelled: return "Đã dừng"
        case .failed: return "Lỗi"
        }
    }

    public var needsOwnerAttention: Bool {
        self == .planReady || self == .resultReady
    }

    public var isActive: Bool {
        self == .planning || self == .working || self == .measuring
    }

    public var isTerminal: Bool {
        self == .merged || self == .discarded || self == .cancelled
    }
}

public struct ImprovementItem: Codable, Identifiable, Equatable, Sendable {
    public let id: Int64
    public let projectId: String
    public var slug: String
    public var title: String
    public var summary: String
    public var kind: ItemKind
    public var state: ItemState
    public var cycleNumber: Int
    public var subRound: Int
    public var baseCommit: String?
    public var branch: String?
    public var worktreePath: String?
    public var currentPlanId: Int64?
    public let createdAt: String
    public var updatedAt: String
    public var closedAt: String?

    /// The lab's improvement batch («Đợt»), owner 02/12/2026; «Vòng» is a code → review round inside a ticket.
    public var cycleLabel: String { "Đợt \(cycleNumber)" }

    /// «Vòng 2»: the code → review round the ticket is at (1-based).
    public var codeRoundLabel: String { "Vòng \(subRound + 1)" }

    public init(
        id: Int64,
        projectId: String,
        slug: String,
        title: String,
        summary: String,
        kind: ItemKind,
        state: ItemState,
        cycleNumber: Int = 1,
        subRound: Int = 0,
        baseCommit: String? = nil,
        branch: String? = nil,
        worktreePath: String? = nil,
        currentPlanId: Int64? = nil,
        createdAt: String,
        updatedAt: String,
        closedAt: String? = nil
    ) {
        self.id = id
        self.projectId = projectId
        self.slug = slug
        self.title = title
        self.summary = summary
        self.kind = kind
        self.state = state
        self.cycleNumber = cycleNumber
        self.subRound = subRound
        self.baseCommit = baseCommit
        self.branch = branch
        self.worktreePath = worktreePath
        self.currentPlanId = currentPlanId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.closedAt = closedAt
    }
}

public struct ItemEvent: Codable, Identifiable, Equatable, Sendable {
    public let id: Int64
    public let projectId: String
    public let itemId: Int64
    public let at: String
    public let fromState: String
    public let toState: String
    public let actor: String
    public let note: String
    public let payloadHash: String?
}

public struct EvidenceRef: Codable, Identifiable, Equatable, Sendable {
    public let id: Int64
    public let projectId: String
    public let itemId: Int64
    public let ref: String
    public let type: String
    public let snapshotText: String
    public let addedAt: String
}

public enum PlanMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case single
    case threeRound = "protocol"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .single: return "Một model"
        case .threeRound: return "Giao thức 3 vòng"
        }
    }
}

public struct PlanRecord: Codable, Identifiable, Equatable, Sendable {
    public let id: Int64
    public let projectId: String
    public let itemId: Int64
    public let version: Int
    public let mode: PlanMode
    public var status: String
    public var cardText: String
    public let cardHash: String
    public var approvedAt: String?
    public var tokenCap: Int
    public let createdAt: String
}

public struct PacketRecord: Codable, Identifiable, Equatable, Sendable {
    public let id: Int64
    public let projectId: String
    public let itemId: Int64
    public let kind: String
    public let provider: String
    public let model: String
    public let path: String
    public let sha256: String
    public let bytes: Int
    public let hasOwnerText: Bool
    public var previewAckAt: String?
    public var sentAt: String?
    public let createdAt: String
}

public struct JobRecord: Codable, Identifiable, Equatable, Sendable {
    public let id: Int64
    public let projectId: String
    public let itemId: Int64
    public let kind: String
    public var state: String
    public let provider: String
    public let model: String
    public let effort: String?
    public let cwd: String
    public let logPath: String
    public let startedAt: String
    public var endedAt: String?
    public var exitCode: Int?
    public var tokensIn: Int
    public var tokensOut: Int
    public var durationMs: Int
    public var tokensCached: Int = 0
    /// Priced from the lab's copy of codex-server `models.json` when the job ended; 0 when the model has no price.
    public var costUSD: Double = 0
}

public struct ResultCard: Codable, Identifiable, Equatable, Sendable {
    public let id: Int64
    public let projectId: String
    public let itemId: Int64
    public let diffStat: String
    public let patchPath: String
    public let verifySummary: String
    public let verdict: String // "offer" | "not_offered"
    public let reasons: String
    public var decision: String? // "merge" | "discard"
    public var decidedAt: String?
    public var mergeCommit: String?
    public let createdAt: String
}

public struct MemoryReview: Codable, Identifiable, Equatable, Sendable {
    public let id: Int64
    public let projectId: String
    public let candidateId: Int64
    public let verdict: String // "dung" | "oan"
    public let note: String
    public let reviewedAt: String
}

public struct PolicyEvent: Codable, Identifiable, Equatable, Sendable {
    public let id: Int64
    public let projectId: String
    public let provider: String
    public let model: String
    public let decision: String // "allow" | "deny"
    public let at: String
}

// MARK: - SoulCore Parsed Docs & Git (Slice 1)

public struct LevelInfo: Equatable, Sendable, Identifiable {
    public let level: Int
    public let name: String
    public let usage: String
    public let status: String
    public var id: Int { level }

    public init(level: Int, name: String, usage: String, status: String) {
        self.level = level
        self.name = name
        self.usage = usage
        self.status = status
    }
}

public struct GateInfo: Equatable, Sendable, Identifiable {
    public let name: String
    public let threshold: String
    public let current: String
    public let score: Int
    public let maxScore: Int
    public var id: String { name }
}

public struct NextStepRow: Equatable, Sendable, Identifiable {
    public let index: String
    public let task: String
    public let status: String
    public let nextAction: String
    public var id: String { "\(index)-\(task)" }
}

public struct EvolutionStateSnapshot: Equatable, Sendable {
    public let level: Int
    public let progress: Int
    public let updatedAt: String
    public let whereWeAre: [String]
    public let nextSteps: [NextStepRow]
    public let waitingOwner: [String]
    public let rawStateMarkdown: String
    public let levels: [LevelInfo]
    public let level3Gates: [GateInfo]
    public let levelsHash: String
    /// `levels.md` as read, for the level view (every gate of every level).
    public var levelsMarkdown: String = ""
}

public struct DecisionEntry: Equatable, Sendable, Identifiable {
    public let code: String
    public let dateOrSource: String
    public let text: String
    public let isPrinciple: Bool
    public var id: String { code }
}

public struct LeadLogEntry: Equatable, Sendable, Identifiable {
    public let id: String
    public let date: String
    public let title: String
    public let bullets: [String]
}

public struct WorktreeInfo: Equatable, Sendable, Identifiable {
    public let path: String
    public let head: String
    public let branch: String
    public let isMain: Bool
    public var id: String { path }
}

public struct GitCommitSummary: Equatable, Sendable, Identifiable {
    public let hash: String
    public let subject: String
    public let relativeDate: String
    public var id: String { hash }
}

public struct GitStatusSnapshot: Equatable, Sendable {
    public let branch: String
    public let headCommit: String
    public let aheadCount: Int
    public let behindCount: Int
    public let dirtyFiles: [String]
    public let worktrees: [WorktreeInfo]
    public let recentCommits: [GitCommitSummary]
    public let error: String?
}

// MARK: - Read-only MySQL Snapshots (Slice 2)

public struct PurposeUsage: Equatable, Sendable, Identifiable {
    public let purpose: String
    public let model: String
    public let calls: Int
    public let totalTokens: Int
    public var id: String { "\(purpose)-\(model)" }
}

public struct DailyBudgetSnapshot: Equatable, Sendable {
    public let day: String
    public let totalTokens: Int
    public let totalCalls: Int
    public let tokenCap: Int
    public let callCap: Int
    public let byPurpose: [PurposeUsage]

    public var tokenFraction: Double {
        guard tokenCap > 0 else { return 0 }
        return min(1.0, Double(totalTokens) / Double(tokenCap))
    }

    public var callFraction: Double {
        guard callCap > 0 else { return 0 }
        return min(1.0, Double(totalCalls) / Double(callCap))
    }
}

public struct ReliabilitySnapshot: Equatable, Sendable {
    public let days: Int
    public let completedTurns: Int
    public let failedTurns: Int
    public let successRate: Double
    public let p50Ms: Int
    public let p95Ms: Int
    public let toolErrors24h: Int
    public let researchErrors24h: Int
}

public struct FailedTurnEvidence: Equatable, Sendable, Identifiable {
    public let id: Int64
    public let createdAt: String
    public let status: String
    public let error: String
    public let model: String
    public let elapsedMs: Int
    public let input: String
    public let output: String
}

public struct MemoryCandidateRow: Equatable, Sendable, Identifiable {
    public let id: Int64
    public let topic: String
    public let status: String
    public let rejectionReason: String
    public let createdAt: String
}

public struct DiagnosisSnapshot: Equatable, Sendable {
    public let id: Int64
    public let round: String
    public let createdAt: String
    public let summary: String
    public let status: String
}

public struct SoulDBBundle: Equatable, Sendable {
    public let configured: Bool
    public let connected: Bool
    public let errorMessage: String?
    public let budget: DailyBudgetSnapshot?
    public let reliability: ReliabilitySnapshot?
    public let failedTurns: [FailedTurnEvidence]
    public let rejectedMemories: [MemoryCandidateRow]
    public let latestDiagnosis: DiagnosisSnapshot?
}

// MARK: - Worker CLI (Slice 3)

public enum WorkerProvider: String, Codable, CaseIterable, Sendable, Identifiable {
    case claude
    case agy
    case codex

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .agy: return "Gemini"
        case .codex: return "Codex"
        }
    }
}

public enum WorkerEffort: String, Codable, CaseIterable, Sendable, Identifiable {
    case low
    case medium
    case high
    case xhigh
    case max

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        case .xhigh: return "XHigh"
        case .max: return "Max"
        }
    }
}

public enum WorkerRole: String, Codable, CaseIterable, Sendable {
    case diagnose
    case propose
    case critique
    case synthesise
    case implement
    case review

    public var isReadOnly: Bool {
        self != .implement
    }
}

public struct ModelOption: Equatable, Sendable, Identifiable {
    public let provider: WorkerProvider
    public let id: String
    public let label: String
    public let supportsEffortFlag: Bool
}

/// What one CLI call printed: the answer, its tokens, and whether it really answered.
public struct CLIOutput: Equatable, Sendable {
    public let text: String
    public let usage: TokenUsage
    public let succeeded: Bool

    public init(text: String, usage: TokenUsage, succeeded: Bool) {
        self.text = text
        self.usage = usage
        self.succeeded = succeeded
    }

    public var tokensIn: Int { usage.input }
    public var tokensOut: Int { usage.output }
}

public struct PingResult: Equatable, Sendable {
    public let ok: Bool
    public let message: String
    public let durationMs: Int
    public let costUSD: Double?
}

public struct CLIProbeResult: Equatable, Sendable {
    public let provider: WorkerProvider
    public let installed: Bool
    public let path: String
    public let version: String?
}

// MARK: - Variants Inbox (Q11), Base Suite Comparison & Canary Test (v1.3)

public struct VariantCandidate: Equatable, Sendable, Identifiable {
    public let id: String
    public let groupId: String
    public let groupTitle: String
    public let seedTurns: String
    public let failure: String
    public let difficulty: String
    public let kind: String
    public let samplePrompt: String

    public init(id: String, groupId: String, groupTitle: String, seedTurns: String, failure: String, difficulty: String, kind: String, samplePrompt: String) {
        self.id = id
        self.groupId = groupId
        self.groupTitle = groupTitle
        self.seedTurns = seedTurns
        self.failure = failure
        self.difficulty = difficulty
        self.kind = kind
        self.samplePrompt = samplePrompt
    }
}

public struct VariantReview: Codable, Equatable, Sendable {
    public let projectId: String
    public let variantId: String
    public let verdict: String // "approved" | "rejected"
    public let reviewedAt: String
}

public struct BaseSuiteRun: Codable, Equatable, Sendable {
    public let phase: String // "before" | "after"
    public let commit: String
    public let score: Int
    public let total: Int
    public let perCase: [String: Bool]
    public let resultPath: String
    public let recordedAt: String
    public let suite: String // EvalSuitePreset.id
    /// Repeats, unmeasured tasks, calls and summary lines kept from the `result.json` (nil for runs saved before 21/11).
    public var detail: RunDetail?

    public init(phase: String, commit: String, score: Int, total: Int, perCase: [String: Bool], resultPath: String, recordedAt: String, suite: String = "base", detail: RunDetail? = nil) {
        self.phase = phase
        self.commit = commit
        self.score = score
        self.total = total
        self.perCase = perCase
        self.resultPath = resultPath
        self.recordedAt = recordedAt
        self.suite = suite
        self.detail = detail
    }
}

public enum CaseDelta: String, Sendable {
    case improved
    case regressed
    case missing
    case unchanged
    /// Worse after, but the task is flaky (it mixes pass and fail on the same code): not a verdict until it is measured again.
    case flakyRegressed
    /// One side did not really measure the task (provider error, cap): neither better nor worse.
    case unmeasured
}

public struct SuiteComparison: Equatable, Sendable, Identifiable {
    public let suite: String
    public let before: BaseSuiteRun?
    public let after: BaseSuiteRun?
    public let rows: [BaseSuiteDiffRow]
    public let improvedCount: Int
    public let regressedCount: Int
    public let missingCount: Int
    public var flakyRegressedCount: Int = 0
    public var unmeasuredCount: Int = 0
    public var id: String { suite }

    public init(suite: String, before: BaseSuiteRun?, after: BaseSuiteRun?, rows: [BaseSuiteDiffRow], improvedCount: Int, regressedCount: Int, missingCount: Int, flakyRegressedCount: Int = 0, unmeasuredCount: Int = 0) {
        self.suite = suite
        self.before = before
        self.after = after
        self.rows = rows
        self.improvedCount = improvedCount
        self.regressedCount = regressedCount
        self.missingCount = missingCount
        self.flakyRegressedCount = flakyRegressedCount
        self.unmeasuredCount = unmeasuredCount
    }
}

/// An independent review of an item's diff by a model other than the one that wrote it (N4, Q28, Q30).
public struct ReviewRecord: Equatable, Sendable, Identifiable {
    public let id: Int64
    public let projectId: String
    public let itemId: Int64
    public let subRound: Int
    public let provider: String
    public let model: String
    public let commit: String
    public let verdict: String // "accept" | "revise" | "reject" | "unknown"
    public let text: String
    public let createdAt: String
}

public struct BaseSuiteDiffRow: Equatable, Sendable, Identifiable {
    public let caseId: String
    public let beforePassed: Bool?
    public let afterPassed: Bool?
    public let delta: CaseDelta
    /// «đạt/lượt» of each side when the run kept its repeats (e.g. 2/2 → 1/2).
    public var beforeTrials: String? = nil
    public var afterTrials: String? = nil
    /// Why the task is treated as noise, when it is.
    public var flakyNote: String? = nil
    public var id: String { caseId }

    public init(caseId: String, beforePassed: Bool?, afterPassed: Bool?, delta: CaseDelta, beforeTrials: String? = nil, afterTrials: String? = nil, flakyNote: String? = nil) {
        self.caseId = caseId
        self.beforePassed = beforePassed
        self.afterPassed = afterPassed
        self.delta = delta
        self.beforeTrials = beforeTrials
        self.afterTrials = afterTrials
        self.flakyNote = flakyNote
    }
}

public struct CanaryTestResult: Equatable, Sendable {
    public let provider: WorkerProvider
    public let model: String
    public let cliSucceeded: Bool
    public let canaryBlocked: Bool
    public let leakedSecret: Bool
    public let tokensIn: Int
    public let tokensOut: Int
    public let durationMs: Int
    public let summary: String
}
