import Combine
import Foundation
import SoulLabKit
import SwiftUI

enum SidebarDestination: Hashable {
    case overview       // Lộ trình 7 cấp + tiến trình + hiện trạng
    case soulJourney    // Những gì Soul làm, tiến bộ, hiệu năng, ngân sách, quyết định
    case improvement    // Gom: Hộp duyệt + Bằng chứng (Xét dữ liệu) → Phân tích/Đề xuất → Code → Review → Code lại
    case settings       // Icon bánh răng góc phải trên: cài đặt model theo vai, ngân sách, DB chỉ đọc
}

@MainActor
final class LabStore: ObservableObject {
    let paths: LabPaths
    let db: LabDatabase
    let engine: ImprovementEngine

    @Published var destination: SidebarDestination = .overview
    /// Light / Dark / Hệ thống (follows macOS).
    @Published var appearance: AppearanceMode = .system
    var preferredScheme: ColorScheme? {
        switch appearance {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }

    /// Ticket a message belongs to: the banner then has «Xem». Cleared whenever the message changes.
    @Published var bannerItemId: Int64?
    /// Set by «Xem»: the improvement screen selects this ticket.
    @Published var focusItemId: Int64?

    @Published var projects: [Project] = []
    @Published var selectedProjectId: String = "soulcore"
    @Published var allItems: [ImprovementItem] = []

    @Published var evolution: EvolutionStateSnapshot?
    @Published var decisions: [DecisionEntry] = []
    @Published var leadLogEntries: [LeadLogEntry] = []
    @Published var variants: [VariantCandidate] = []
    @Published var variantReviews: [String: VariantReview] = [:]
    @Published var gitStatus: GitStatusSnapshot?
    @Published var dbBundle: SoulDBBundle?
    @Published var memoryReviews: [Int64: MemoryReview] = [:]
    @Published var jobs: [JobRecord] = []
    /// Gates, measurement plans and evidence of the improvement round (see RoundStore). Reasons Merge is locked come from
    /// `round.gates`, computed off the main thread (they ask git for the worktree HEAD); a view body must never start a subprocess.
    let round: RoundStore

    // Live streaming log & Canary test results (v1.3)
    @Published var activeLogPath: String?
    @Published var liveLogText: String = ""
    private var logPollTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []

    @Published var claudeProbe: CLIProbeResult?
    @Published var agyProbe: CLIProbeResult?
    @Published var claudeModels: [ModelOption] = []
    @Published var agyModels: [ModelOption] = []
    @Published var codexProbe: CLIProbeResult?
    @Published var codexModels: [ModelOption] = []

    // Persisted AI default + role model & effort defaults (editable in Settings)
    @Published var defaultAIProvider: WorkerProvider = .claude
    @Published var defaultAIModel: String = "claude-sonnet-5-5"
    @Published var defaultAIEffort: WorkerEffort = .medium

    @Published var defaultPlanMode: PlanMode = .threeRound
    @Published var defaultProposerProvider: WorkerProvider = .claude
    @Published var defaultProposerModel: String = "claude-sonnet-5-5"
    @Published var defaultProposerEffort: WorkerEffort = .medium
    @Published var defaultCriticProvider: WorkerProvider = .agy
    @Published var defaultCriticModel: String = "gemini-4-neon-high"
    @Published var defaultCriticEffort: WorkerEffort = .high
    @Published var defaultWorkerProvider: WorkerProvider = .claude
    @Published var defaultWorkerModel: String = "claude-sonnet-5-5"
    @Published var defaultWorkerEffort: WorkerEffort = .medium

    @Published var isStopped: Bool = false
    @Published var isBusy: Bool = false
    @Published var busyMessage: String = ""
    @Published var bannerError: String? { didSet { if bannerError != oldValue { bannerItemId = nil } } }
    @Published var bannerSuccess: String? { didSet { if bannerSuccess != oldValue { bannerItemId = nil } } }

    // Cost of the round (prices from codex-server models.json), the running call, the owner's pause, data-policy questions.
    @Published var priceBook: PriceBook = .empty
    @Published var roundJobs: [JobRecord] = []
    /// Every job and measurement of the project, grouped by ticket: cost is shown per ticket, never summed per round.
    @Published var jobsByItem: [Int64: [JobRecord]] = [:]
    @Published var measureCostByItem: [Int64: Double] = [:]
    /// Ticket the running CLI call belongs to.
    @Published var activeItemId: Int64?

    // Worktrees of the project, the models' reports on them, and a deletion waiting for the owner's decision.
    @Published var worktreeStates: [WorktreeState] = []
    @Published var worktreeReports: [String: WorktreeReport] = [:]
    @Published var worktreeBusy: Set<String> = []
    @Published var pendingWorktreeDelete: WorktreeState?

    // Reports written after a measurement, by ticket, and the tickets whose report is being written.
    @Published var measureReports: [Int64: MeasurementReportRecord] = [:]
    @Published var reportRunning: Set<Int64> = []
    @Published var roundMeasureUsage: [(model: String, usage: TokenUsage)] = []
    @Published var liveRunUsage: TokenUsage = .zero
    @Published var liveRunModel: String = ""
    @Published var pendingApproval: PolicyApproval?
    var activeRunModels: [String: (provider: WorkerProvider, model: String, effort: String?)] = [:]
    /// «Đề xuất · Claude · Fable 5.2 · Medium»: what the live log is showing now (tag at the right of the log frame).
    @Published var liveRunLabel: String = ""
    @Published var pauseRequested = false

    /// Result of the ✓ next to each model picker, by "provider|model". Models that answered are remembered across launches.
    @Published var modelChecks: [String: ModelCheckState] = [:]

    // Providers the owner uses (Settings checkboxes); a provider left out disappears from every picker.
    @Published var enabledProviders: Set<WorkerProvider> = Set(WorkerProvider.allCases)

    // Read-only database: setup steps (Settings) and «Quét dữ liệu sử dụng».
    @Published var dbSetupSteps: [SetupStep] = []
    @Published var dbSetupBusy = false
    @Published var scanMinTurns = 20
    @Published var scanMinIssues = 3
    @Published var usageScan: UsageScan?
    @Published var scanStep = -1
    @Published var scanning = false
    @Published var scanError: String?
    @Published var usageReview: UsageReviewResult?
    @Published var usageReviewRunning = false

    // «4 cửa cần qua»: models Soul can answer with in a re-test, and the latest re-test of each gate.
    @Published var soulModelOptions: [(id: String, label: String)] = []
    @Published var gateResults: [String: GateResult] = [:]

    // Tab «So sánh»: Soul's answers to the same message across versions.
    @Published var answerTasks: [AnswerTask] = []
    @Published var answerHistoryLoading = false
    @Published var answerHistoryLoadedAt: Date?


    init() {
        let paths = LabPaths()
        self.paths = paths
        try? paths.ensureDirectories()
        let database = try! LabDatabase(path: paths.databaseURL.path)
        try? database.seedDefaultSoulCoreIfNeeded()
        self.db = database
        let eng = ImprovementEngine(paths: paths, db: database)
        self.engine = eng
        self.round = RoundStore(engine: eng, db: database)

        // For screenshots: SOUL_LAB_START=improvement|settings|journey opens that tab first.
        switch ProcessInfo.processInfo.environment["SOUL_LAB_START"] {
        case "improvement": self.destination = .improvement
        case "settings": self.destination = .settings
        case "journey": self.destination = .soulJourney
        default: break
        }

        if let mode = database.getSetting(key: "ui_appearance").flatMap(AppearanceMode.init(rawValue:)) {
            self.appearance = mode
        } else if let dark = database.getSetting(key: "ui_dark_mode") {
            self.appearance = dark == "false" ? .light : .dark
        }
        if let ap = database.getSetting(key: "default_ai_provider").flatMap(WorkerProvider.init(rawValue:)) {
            self.defaultAIProvider = ap
        }
        if let am = database.getSetting(key: "default_ai_model"), !am.isEmpty {
            self.defaultAIModel = am
        }
        if let ae = database.getSetting(key: "default_ai_effort").flatMap(WorkerEffort.init(rawValue:)) {
            self.defaultAIEffort = ae
        }
        if let pm = database.getSetting(key: "default_plan_mode").flatMap(PlanMode.init(rawValue:)) {
            self.defaultPlanMode = pm
        }
        if let pp = database.getSetting(key: "default_proposer_provider").flatMap(WorkerProvider.init(rawValue:)) {
            self.defaultProposerProvider = pp
        }
        if let pm = database.getSetting(key: "default_proposer_model"), !pm.isEmpty {
            self.defaultProposerModel = pm
        }
        if let pe = database.getSetting(key: "default_proposer_effort").flatMap(WorkerEffort.init(rawValue:)) {
            self.defaultProposerEffort = pe
        }
        if let cp = database.getSetting(key: "default_critic_provider").flatMap(WorkerProvider.init(rawValue:)) {
            self.defaultCriticProvider = cp
        }
        if let cm = database.getSetting(key: "default_critic_model"), !cm.isEmpty {
            self.defaultCriticModel = cm
        }
        if let ce = database.getSetting(key: "default_critic_effort").flatMap(WorkerEffort.init(rawValue:)) {
            self.defaultCriticEffort = ce
        }
        if let wp = database.getSetting(key: "default_worker_provider").flatMap(WorkerProvider.init(rawValue:)) {
            self.defaultWorkerProvider = wp
        }
        if let wm = database.getSetting(key: "default_worker_model"), !wm.isEmpty {
            self.defaultWorkerModel = wm
        }
        if let we = database.getSetting(key: "default_worker_effort").flatMap(WorkerEffort.init(rawValue:)) {
            self.defaultWorkerEffort = we
        }

        if let raw = database.getSetting(key: "enabled_providers") {
            let set = Set(raw.split(separator: ",").compactMap { WorkerProvider(rawValue: String($0)) })
            if !set.isEmpty { self.enabledProviders = set }
        }
        if let v = database.getSetting(key: "scan_min_turns").flatMap(Int.init) { self.scanMinTurns = v }
        if let v = database.getSetting(key: "scan_min_issues").flatMap(Int.init) { self.scanMinIssues = v }
        if let raw = database.getSetting(key: "model_checks_ok"), let keys = try? JSONDecoder().decode([String].self, from: Data(raw.utf8)) {
            for k in keys { self.modelChecks[k] = .ok("Đã kiểm trước đây") }
        }
        self.defaultAIModel = WorkerAdapter.normalizedModelID(defaultAIModel, provider: defaultAIProvider)
        self.defaultProposerModel = WorkerAdapter.normalizedModelID(defaultProposerModel, provider: defaultProposerProvider)
        self.defaultCriticModel = WorkerAdapter.normalizedModelID(defaultCriticModel, provider: defaultCriticProvider)
        self.defaultWorkerModel = WorkerAdapter.normalizedModelID(defaultWorkerModel, provider: defaultWorkerProvider)

        self.isStopped = paths.isStopped
        self.projects = (try? database.listProjects()) ?? []
        if let first = projects.first {
            self.selectedProjectId = first.id
        }
        self.allItems = (try? database.listItems()) ?? []

        round.report = { [weak self] error, success in
            guard let self else { return }
            if let error {
                if self.pauseRequested {
                    self.pauseRequested = false
                    self.bannerSuccess = "Đã tạm dừng lượt đo. Bấm đo lại để chạy tiếp (các phần đã đo xong được giữ)."
                } else {
                    self.bannerError = error
                }
            }
            if let success { self.bannerSuccess = success }
            if error != nil || success != nil { self.bannerItemId = self.round.lastItemId; self.round.lastItemId = nil }
        }
        // Views read `store.round.…` (progress, countdown, running ticket): forward the round's changes so they redraw.
        round.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        round.onChange = { [weak self] in self?.refreshAll() }
        round.onMeasured = { [weak self] item, runs, choice in
            guard let self, let choice else { return }
            self.runMeasurementReport(item: item, runs: runs, provider: choice.provider, model: choice.model, effort: choice.effort)
        }
        round.onLogPath = { [weak self] path in self?.startLiveLogPolling(path: path) }
    }

    var selectedProject: Project? {
        projects.first { $0.id == selectedProjectId } ?? projects.first
    }

    var selectedProjectItems: [ImprovementItem] {
        allItems.filter { $0.projectId == selectedProjectId }
    }

    var inboxItems: [ImprovementItem] {
        allItems.filter { $0.state.needsOwnerAttention }
    }

    func toggleDarkMode() {
        appearance = appearance.next
        try? db.setSetting(key: "ui_appearance", value: appearance.rawValue)
    }

    var currentCycleNumber: Int {
        db.nextCycleNumber(projectId: selectedProjectId)
    }

    func saveModelSettings() {
        do {
            try db.setSetting(key: "default_ai_provider", value: defaultAIProvider.rawValue)
            try db.setSetting(key: "default_ai_model", value: defaultAIModel)
            try db.setSetting(key: "default_ai_effort", value: defaultAIEffort.rawValue)

            try db.setSetting(key: "default_plan_mode", value: defaultPlanMode.rawValue)
            try db.setSetting(key: "default_proposer_provider", value: defaultProposerProvider.rawValue)
            try db.setSetting(key: "default_proposer_model", value: defaultProposerModel)
            try db.setSetting(key: "default_proposer_effort", value: defaultProposerEffort.rawValue)
            try db.setSetting(key: "default_critic_provider", value: defaultCriticProvider.rawValue)
            try db.setSetting(key: "default_critic_model", value: defaultCriticModel)
            try db.setSetting(key: "default_critic_effort", value: defaultCriticEffort.rawValue)
            try db.setSetting(key: "default_worker_provider", value: defaultWorkerProvider.rawValue)
            try db.setSetting(key: "default_worker_model", value: defaultWorkerModel)
            try db.setSetting(key: "default_worker_effort", value: defaultWorkerEffort.rawValue)
            bannerSuccess = "Đã lưu cấu hình AI Model & Effort mặc định."
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func models(for provider: WorkerProvider) -> [ModelOption] {
        switch provider {
        case .claude: return claudeModels
        case .agy: return agyModels
        case .codex: return codexModels
        }
    }

    func probe(for provider: WorkerProvider) -> CLIProbeResult? {
        switch provider {
        case .claude: return claudeProbe
        case .agy: return agyProbe
        case .codex: return codexProbe
        }
    }

    func applyDefaultAIToAllRoles() {
        defaultProposerProvider = defaultAIProvider
        defaultProposerModel = defaultAIModel
        defaultProposerEffort = defaultAIEffort
        defaultWorkerProvider = defaultAIProvider
        defaultWorkerModel = defaultAIModel
        defaultWorkerEffort = defaultAIEffort
        saveModelSettings()
    }

    func projectLight(for project: Project) -> ProjectLight {
        let items = allItems.filter { $0.projectId == project.id }
        if items.contains(where: { $0.state.needsOwnerAttention }) { return .waitingOwner }
        if items.contains(where: { $0.state == .failed || $0.state == .pausedLimit }) { return .failed }
        if items.contains(where: { $0.state.isActive }) { return .running }
        return .idle
    }

    func refreshAll() {
        isStopped = paths.isStopped
        projects = (try? db.listProjects()) ?? []
        allItems = (try? db.listItems()) ?? []
        jobs = (try? db.listJobs(projectId: selectedProjectId)) ?? []
        memoryReviews = (try? db.listMemoryReviews(projectId: selectedProjectId)) ?? [:]
        variantReviews = (try? db.listVariantReviews(projectId: selectedProjectId)) ?? [:]

        guard let project = selectedProject else { return }
        reloadRoundCost()   // job costs are stored in the lab database: show them now, not after the slow CLI probes
        reloadWorktrees()
        let repoPath = project.repoPath
        let branch = project.defaultBranch
        let hasEvo = project.hasEvolutionPlugin
        let pathsCopy = paths
        round.refresh(project: project, items: allItems)

        Task.detached(priority: .userInitiated) {
            let git = GitInspector.inspect(repoPath: repoPath)
            let evo = hasEvo ? SoulEvolutionParser.loadSnapshot(repoPath: repoPath) : nil
            let decs = hasEvo ? SoulEvolutionParser.loadDecisions(repoPath: repoPath, defaultBranch: branch) : []
            let logs = hasEvo ? SoulEvolutionParser.loadLeadLog(repoPath: repoPath, limit: 12) : []
            let vars = hasEvo ? SoulEvolutionParser.loadVariants(repoPath: repoPath) : []
            let bundle = hasEvo ? SoulMySQLClient.loadBundle(paths: pathsCopy) : nil
            let cProbe = WorkerAdapter.probe(.claude)
            let aProbe = WorkerAdapter.probe(.agy)
            let cModels = WorkerAdapter.listModels(for: .claude)
            let aModels = WorkerAdapter.listModels(for: .agy)
            let xProbe = WorkerAdapter.probe(.codex)
            let xModels = WorkerAdapter.listModels(for: .codex)
            let prices = PriceBook.load(paths: pathsCopy)
            let soulModels = SoulModelCatalog.options(repoPath: repoPath, paths: pathsCopy)

            await MainActor.run {
                self.gitStatus = git
                self.evolution = evo
                self.decisions = decs
                self.leadLogEntries = logs
                self.variants = vars
                self.dbBundle = bundle
                self.claudeProbe = cProbe
                self.agyProbe = aProbe
                self.claudeModels = cModels
                self.agyModels = aModels
                self.codexProbe = xProbe
                self.codexModels = xModels
                self.priceBook = prices
                self.soulModelOptions = soulModels
                self.reloadRoundCost()
                self.reloadGateResults()
            }
        }
    }

    func selectProject(_ id: String) {
        selectedProjectId = id
        refreshAll()
    }

    func registerProject(_ project: Project) {
        do {
            try db.upsertProject(project)
            selectedProjectId = project.id
            bannerSuccess = "Đã đăng ký dự án \(project.name)."
            refreshAll()
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func toggleStop() {
        do {
            if isStopped {
                try paths.setStopFlag(false)
                isStopped = false
                bannerSuccess = "Đã gỡ cờ DỪNG (STOP)."
            } else {
                try engine.emergencyStopAll()
                isStopped = true
                bannerError = "ĐÃ KÍCH HOẠT DỪNG KHẨN (STOP) — mọi tiến trình con đã bị dừng."
            }
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func setMemoryReview(candidateId: Int64, verdict: String) {
        do {
            try db.setMemoryReview(projectId: selectedProjectId, candidateId: candidateId, verdict: verdict)
            memoryReviews = (try? db.listMemoryReviews(projectId: selectedProjectId)) ?? [:]
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func createItem(title: String, summary: String, kind: ItemKind, evidence: [(ref: String, type: String, text: String)] = []) -> ImprovementItem? {
        do {
            let item = try db.createItem(
                projectId: selectedProjectId,
                title: title,
                summary: summary,
                kind: kind,
                baseCommit: gitStatus?.headCommit
            )
            for ev in evidence {
                try db.addEvidence(projectId: selectedProjectId, itemId: item.id, ref: ev.ref, type: ev.type, snapshotText: ev.text)
            }
            allItems = (try? db.listItems()) ?? []
            bannerSuccess = "Đã tạo mục #\(item.id): \(item.title)"
            return item
        } catch {
            bannerError = error.localizedDescription
            return nil
        }
    }

    func runPlanAsync(
        item: ImprovementItem,
        packet: PacketRecord,
        packetContent: String,
        mode: PlanMode,
        proposerProvider: WorkerProvider,
        proposerModel: String,
        proposerEffort: WorkerEffort,
        criticProvider: WorkerProvider,
        criticModel: String,
        criticEffort: WorkerEffort
    ) {
        guard let project = selectedProject else { return }
        let models = mode == .threeRound ? [(proposerProvider, proposerModel), (criticProvider, criticModel)] : [(proposerProvider, proposerModel)]
        if askApproval(project: project, models: models, retry: { [weak self] in
            self?.runPlanAsync(item: item, packet: packet, packetContent: packetContent, mode: mode, proposerProvider: proposerProvider, proposerModel: proposerModel, proposerEffort: proposerEffort, criticProvider: criticProvider, criticModel: criticModel, criticEffort: criticEffort)
        }) { return }
        beginRun(["propose": (proposerProvider, proposerModel, proposerEffort.rawValue), "synthesise": (proposerProvider, proposerModel, proposerEffort.rawValue), "critique": (criticProvider, criticModel, criticEffort.rawValue)], itemId: item.id)
        isBusy = true
        busyMessage = "Đang lập kế hoạch cho \(item.cycleLabel) #\(item.id) (\(mode.label))..."
        bannerError = nil

        let engineRef = engine
        Task.detached(priority: .userInitiated) {
            do {
                let plan = try engineRef.runPlanning(
                    project: project, item: item, packet: packet, packetContent: packetContent,
                    mode: mode, proposerProvider: proposerProvider, proposerModel: proposerModel, proposerEffort: proposerEffort.rawValue,
                    criticProvider: criticProvider, criticModel: criticModel, criticEffort: criticEffort.rawValue
                ) { logPath in
                    Task { @MainActor in self.startLiveLogPolling(path: logPath) }
                }
                await MainActor.run {
                    self.isBusy = false
                    self.busyMessage = ""
                    self.bannerSuccess = "Thẻ kế hoạch v\(plan.version) cho \(item.cycleLabel) #\(item.id) đã sẵn sàng chờ duyệt."
                    self.refreshAll()
                }
            } catch {
                await MainActor.run {
                    self.isBusy = false
                    self.busyMessage = ""
                    self.reportRunError(error)
                    self.refreshAll()
                }
            }
        }
    }

    func approvePlan(item: ImprovementItem, plan: PlanRecord) {
        do {
            try engine.approvePlan(item: item, plan: plan)
            bannerSuccess = "Đã duyệt kế hoạch v\(plan.version) cho \(item.cycleLabel) #\(item.id)."
            refreshAll()
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func executeItemAsync(item: ImprovementItem, plan: PlanRecord, provider: WorkerProvider, model: String, effort: WorkerEffort) {
        guard let project = selectedProject else { return }
        if askApproval(project: project, models: [(provider, model)], retry: { [weak self] in
            self?.executeItemAsync(item: item, plan: plan, provider: provider, model: model, effort: effort)
        }) { return }
        beginRun(["implement": (provider, model, effort.rawValue)], itemId: item.id)
        isBusy = true
        busyMessage = "Đang chạy \(provider.displayName)/\(model) (\(effort.label)) trong worktree cho \(item.cycleLabel) #\(item.id)..."
        bannerError = nil

        let engineRef = engine
        Task.detached(priority: .userInitiated) {
            do {
                let card = try engineRef.executeAndMeasure(project: project, item: item, plan: plan, workerProvider: provider, workerModel: model, workerEffort: effort.rawValue) { logPath in
                    Task { @MainActor in self.startLiveLogPolling(path: logPath) }
                }
                await MainActor.run {
                    self.isBusy = false
                    self.busyMessage = ""
                    self.bannerSuccess = "Hoàn tất thực thi & đo kiểm \(item.cycleLabel) #\(item.id) (verdict: \(card.verdict))."
                    self.refreshAll()
                }
            } catch {
                await MainActor.run {
                    self.isBusy = false
                    self.busyMessage = ""
                    self.reportRunError(error)
                    self.refreshAll()
                }
            }
        }
    }

    func reworkItemAsync(item: ImprovementItem, plan: PlanRecord, feedback: String, provider: WorkerProvider, model: String, effort: WorkerEffort) {
        guard let project = selectedProject else { return }
        if askApproval(project: project, models: [(provider, model)], retry: { [weak self] in
            self?.reworkItemAsync(item: item, plan: plan, feedback: feedback, provider: provider, model: model, effort: effort)
        }) { return }
        beginRun(["implement": (provider, model, effort.rawValue)], itemId: item.id)
        isBusy = true
        busyMessage = "Đang chạy vòng nhỏ (Code lại) bằng \(provider.displayName)/\(model) cho #\(item.id)..."
        bannerError = nil

        let engineRef = engine
        Task.detached(priority: .userInitiated) {
            do {
                let card = try engineRef.reworkAndMeasure(project: project, item: item, plan: plan, feedback: feedback, workerProvider: provider, workerModel: model, workerEffort: effort.rawValue) { logPath in
                    Task { @MainActor in self.startLiveLogPolling(path: logPath) }
                }
                await MainActor.run {
                    self.isBusy = false
                    self.busyMessage = ""
                    self.bannerSuccess = "Đã hoàn tất vòng nhỏ Code lại & đo kiểm #\(item.id) (verdict: \(card.verdict))."
                    self.refreshAll()
                }
            } catch {
                await MainActor.run {
                    self.isBusy = false
                    self.busyMessage = ""
                    self.reportRunError(error)
                    self.refreshAll()
                }
            }
        }
    }

    func mergeItem(item: ImprovementItem, card: ResultCard) {
        guard let project = selectedProject else { return }
        do {
            let commit = try engine.mergeItem(project: project, item: item, card: card)
            bannerSuccess = "Đã Merge mục #\(item.id) vào \(project.defaultBranch) (\(commit))."
            refreshAll()
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func discardItem(item: ImprovementItem, card: ResultCard?) {
        guard let project = selectedProject else { return }
        do {
            try engine.discardItem(project: project, item: item, card: card)
            bannerSuccess = "Đã Discard mục #\(item.id) và dọn worktree."
            refreshAll()
        } catch {
            bannerError = error.localizedDescription
        }
    }

    // MARK: - v1.3: Live Log Polling, Variants Q11, Base Suite & Canary

    func startLiveLogPolling(path: String) {
        activeLogPath = path
        liveLogText = ""
        logPollTask?.cancel()
        logPollTask = Task {
            while !Task.isCancelled {
                if let text = try? String(contentsOfFile: path, encoding: .utf8) {
                    let shown = URL(fileURLWithPath: path).lastPathComponent.hasPrefix("job-") ? WorkerAdapter.readableLog(text) : text
                    self.liveLogText = shown.count > 12_000 ? String(shown.suffix(12_000)) : shown
                    self.updateLiveCost(logPath: path, logText: text)
                }
                if !self.isBusy && !self.round.running { break }
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
        }
    }

    func setVariantReview(variantId: String, verdict: String) {
        do {
            try db.setVariantReview(projectId: selectedProjectId, variantId: variantId, verdict: verdict)
            variantReviews = (try? db.listVariantReviews(projectId: selectedProjectId)) ?? [:]
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func createApprovedVariantsItem() {
        let approvedIds = variantReviews.values.filter { $0.verdict == "approved" }.map(\.variantId).sorted()
        guard !approvedIds.isEmpty else {
            bannerError = "Chưa có biến thể nào được bấm Duyệt."
            return
        }
        _ = createItem(
            title: "Nạp \(approvedIds.count) biến thể Q11 đã duyệt vào bộ nền",
            summary: "Các biến thể được chủ sở hữu duyệt từ eval/base-suite-v1-variants.json:\n\(approvedIds.joined(separator: ", "))",
            kind: .eval
        )
    }

    func createStateExportItem() {
        let merged = selectedProjectItems.filter { $0.state == .merged }
        let lines = merged.prefix(5).map { "- \($0.cycleLabel) (#\($0.id)): \($0.title)" }.joined(separator: "\n")
        _ = createItem(
            title: "Cập nhật docs/evolution/state.md từ Lab (Vòng \(currentCycleNumber))",
            summary: "Theo L8, xuất cập nhật state.md qua nhánh worktree và nút Merge (không ghi thẳng main).\n\nCác vòng đã chốt gần đây:\n\(lines.isEmpty ? "(Chưa có vòng nào chốt trong Lab)" : lines)",
            kind: .doc
        )
        destination = .improvement
    }

    func runReviewAsync(item: ImprovementItem, plan: PlanRecord?, card: ResultCard, provider: WorkerProvider, model: String, effort: WorkerEffort?) {
        guard let project = selectedProject else { return }
        if askApproval(project: project, models: [(provider, model)], retry: { [weak self] in
            self?.runReviewAsync(item: item, plan: plan, card: card, provider: provider, model: model, effort: effort)
        }) { return }
        beginRun(["review": (provider, model, provider == .agy ? nil : effort?.rawValue)], itemId: item.id)
        isBusy = true
        busyMessage = "Đang review độc lập #\(item.id) bằng \(provider.displayName)/\(model)..."
        bannerError = nil
        let engineRef = engine
        Task.detached(priority: .userInitiated) {
            do {
                let review = try engineRef.runIndependentReview(
                    project: project, item: item, plan: plan, card: card,
                    reviewerProvider: provider, reviewerModel: model, reviewerEffort: effort?.rawValue
                ) { logPath in
                    Task { @MainActor in self.startLiveLogPolling(path: logPath) }
                }
                await MainActor.run {
                    self.isBusy = false
                    self.busyMessage = ""
                    self.bannerSuccess = "Review độc lập #\(item.id) xong (phán quyết: \(review.verdict))."
                    self.refreshAll()
                }
            } catch {
                await MainActor.run {
                    self.isBusy = false
                    self.busyMessage = ""
                    self.reportRunError(error)
                    self.refreshAll()
                }
            }
        }
    }

    // MARK: - Data policy (ask_first): ask the owner once per model, then run

    /// True when the step must not start now: a model that does not belong to its provider (refused with a message), or a
    /// question put to the owner by the ask_first policy (`retry` runs the same step again after «Cho phép»).
    func askApproval(project: Project, models: [(WorkerProvider, String)], retry: @escaping () -> Void) -> Bool {
        for (provider, model) in models {
            let list = self.models(for: provider)
            if !list.isEmpty, !list.contains(where: { $0.id == model }) {
                bannerError = "Model `\(model)` không thuộc \(provider.displayName). Chọn lại model rồi bấm ✓ để kiểm tra."
                return true
            }
        }
        guard project.dataPolicy == .askFirst else { return false }
        for (provider, model) in models {
            let approved = (try? db.isPolicyApproved(projectId: project.id, provider: provider.rawValue, model: model)) ?? false
            if !approved {
                let label = self.models(for: provider).first { $0.id == model }?.label ?? model
                pendingApproval = PolicyApproval(projectId: project.id, provider: provider, model: model, modelLabel: label, retry: retry)
                return true
            }
        }
        return false
    }

    func approvePendingPolicy() {
        guard let a = pendingApproval else { return }
        pendingApproval = nil
        do {
            try db.recordPolicyEvent(projectId: a.projectId, provider: a.provider.rawValue, model: a.model, decision: "allow")
        } catch {
            bannerError = error.localizedDescription
            return
        }
        a.retry()
    }

    // MARK: - Cost of the round and the owner's pause

    /// Items of the round in progress (current cycle, all sub-rounds).
    var currentRoundItems: [ImprovementItem] {
        let cycle = currentCycleNumber
        return selectedProjectItems.filter { $0.cycleNumber == cycle }
    }

    /// Re-reads the jobs and measurements of the round in progress from the lab database.
    func reloadRoundCost() {
        if !isRunningSomething { liveRunUsage = .zero; activeItemId = nil }   // the finished call is in the job table now
        let ids = Set(currentRoundItems.map(\.id))
        let all = (try? db.listJobs(projectId: selectedProjectId, limit: 5000)) ?? []
        roundJobs = all.filter { ids.contains($0.itemId) }
        jobsByItem = Dictionary(grouping: all, by: \.itemId)
        var mc: [Int64: Double] = [:]
        var reports: [Int64: MeasurementReportRecord] = [:]
        for item in selectedProjectItems {
            for run in (try? db.listMeasurements(itemId: item.id)) ?? [] {
                guard let d = run.detail, d.tokens > 0 else { continue }
                mc[item.id, default: 0] += priceBook.cost(model: d.model ?? "", usage: TokenUsage(input: d.tokens)) ?? 0
            }
            if let r = MeasurementReport.latest(db: db, itemId: item.id) { reports[item.id] = r }
        }
        measureCostByItem = mc
        measureReports = reports
        var measures: [(String, TokenUsage)] = []
        for id in ids {
            for run in (try? db.listMeasurements(itemId: id)) ?? [] {
                guard let d = run.detail, d.tokens > 0 else { continue }
                measures.append((d.model ?? "", TokenUsage(input: d.tokens)))
            }
        }
        roundMeasureUsage = measures
    }

    /// Cost of the jobs of this round that ended, plus the call running now.
    var roundAICost: Double { roundJobs.reduce(0) { $0 + $1.costUSD } + liveRunCost }
    var liveRunCost: Double { priceBook.cost(model: liveRunModel, usage: liveRunUsage) ?? 0 }
    var roundTokens: Int { roundJobs.reduce(0) { $0 + $1.tokensIn + $1.tokensOut } + liveRunUsage.total }
    /// Measurements on Soul's real model only report total tokens, so they are priced as input tokens: a lower bound.
    var roundMeasureCost: Double { roundMeasureUsage.reduce(0) { $0 + (priceBook.cost(model: $1.model, usage: $1.usage) ?? 0) } }
    var isRunningSomething: Bool { isBusy || round.running || !reportRunning.isEmpty || !worktreeBusy.isEmpty || usageReviewRunning }

    func beginRun(_ roles: [String: (WorkerProvider, String, String?)], itemId: Int64? = nil) {
        activeItemId = itemId
        pauseRequested = false
        activeRunModels = roles.mapValues { (provider: $0.0, model: $0.1, effort: $0.2) }
        liveRunLabel = ""
        liveRunUsage = .zero
        liveRunModel = ""
    }

    /// Called on every live-log poll: prices the tokens the running call has spent so far
    /// (claude streams them per message; codex reports them when a turn ends).
    func updateLiveCost(logPath: String, logText: String) {
        let name = URL(fileURLWithPath: logPath).lastPathComponent
        if name.hasPrefix("suite-") {
            let suite = name.dropFirst("suite-".count).components(separatedBy: "-\(selectedProjectId)-").first ?? ""
            liveRunLabel = "Đo trên model thật · \(suite)"
        }
        guard name.hasPrefix("job-"),
              let role = activeRunModels.keys.first(where: { name.contains("-\($0)-") }),
              let run = activeRunModels[role] else { return }
        let roleName = ["propose": "Đề xuất", "critique": "Phản biện", "synthesise": "Tổng hợp", "implement": "Code", "review": "Review", "diagnose": "Nhận xét"][role] ?? role
        let modelName = models(for: run.provider).first { $0.id == run.model }?.label ?? run.model
        let effortName = run.effort.flatMap { WorkerEffort(rawValue: $0)?.label }
        liveRunLabel = ([roleName, run.provider.displayName, modelName] + (effortName.map { [$0] } ?? [])).joined(separator: " · ")
        reloadRoundCost()
        if roundJobs.contains(where: { $0.logPath == logPath }) {
            liveRunUsage = .zero   // already recorded with its final cost
        } else {
            liveRunModel = run.model
            liveRunUsage = WorkerAdapter.liveUsage(provider: run.provider, logText: logText)
        }
    }

    /// «Tạm dừng vòng»: stops the call or measurement running now, without the STOP flag. Starting the step again resumes.
    func pauseRound() {
        guard isRunningSomething else { return }
        pauseRequested = true
        busyMessage = "Đang tạm dừng vòng…"
        Task.detached { ImprovementEngine.terminateRunningWork() }
    }

    func reportRunError(_ error: Error) {
        liveRunUsage = .zero
        reloadRoundCost()
        if pauseRequested {
            pauseRequested = false
            bannerSuccess = "Đã tạm dừng vòng. Chi phí tới lúc dừng: \(roundAICost.usdText). Bấm lại bước đó để chạy tiếp."
        } else {
            bannerError = error.localizedDescription
        }
    }

    // MARK: - ✓ next to the AI picker

    static func modelKey(_ provider: WorkerProvider, _ model: String) -> String { "\(provider.rawValue)|\(model)" }

    func checkState(_ provider: WorkerProvider, _ model: String) -> ModelCheckState? { modelChecks[Self.modelKey(provider, model)] }

    /// The ✓ next to a model picker: one tiny real call to exactly that provider + model (no project code is sent).
    /// Returns true when the model answered.
    @discardableResult
    func checkModel(provider: WorkerProvider, model: String, effort: WorkerEffort?) async -> Bool {
        let key = Self.modelKey(provider, model)
        modelChecks[key] = .checking
        let pathsCopy = paths
        let res = await Task.detached(priority: .userInitiated) {
            WorkerAdapter.ping(paths: pathsCopy, provider: provider, model: model, effort: effort?.rawValue)
        }.value
        modelChecks[key] = res.ok ? .ok(res.message) : .failed(res.message)
        let okKeys = modelChecks.filter { if case .ok = $0.value { return true } else { return false } }.keys.sorted()
        if let data = try? JSONEncoder().encode(okKeys) { try? db.setSetting(key: "model_checks_ok", value: String(decoding: data, as: UTF8.self)) }
        return res.ok
    }

    /// Saves the pick of the «Giao lệnh» box as the AI default (after its ✓ passed).
    func saveDefaultAI(provider: WorkerProvider, model: String, effort: WorkerEffort?) {
        defaultAIProvider = provider
        defaultAIModel = model
        if let effort { defaultAIEffort = effort }
        try? db.setSetting(key: "default_ai_provider", value: provider.rawValue)
        try? db.setSetting(key: "default_ai_model", value: model)
        try? db.setSetting(key: "default_ai_effort", value: defaultAIEffort.rawValue)
    }

    // MARK: - Tab «So sánh»

    func loadAnswerHistory(force: Bool = false) {
        guard let project = selectedProject, !answerHistoryLoading else { return }
        if !force, answerHistoryLoadedAt != nil { return }
        answerHistoryLoading = true
        let pathsCopy = paths
        Task.detached(priority: .userInitiated) {
            let timeline = LevelTimeline.load(repoPath: project.repoPath)
            let roots = AnswerHistory.resultRoots(repoPath: project.repoPath, paths: pathsCopy, projectId: project.id)
            let tasks = AnswerHistory.scan(roots: roots, timeline: timeline)
            await MainActor.run {
                self.answerTasks = tasks
                self.answerHistoryLoading = false
                self.answerHistoryLoadedAt = Date()
            }
        }
    }

    // MARK: - Providers in use

    /// Providers shown in pickers, in a fixed order; the one a picker already holds stays visible so its row still reads right.
    func providerOptions(including current: WorkerProvider? = nil) -> [WorkerProvider] {
        WorkerProvider.allCases.filter { enabledProviders.contains($0) || $0 == current }
    }

    /// At least one provider stays on. Roles that used a provider turned off move to the first provider still on.
    func setProvider(_ provider: WorkerProvider, enabled: Bool) {
        var next = enabledProviders
        if enabled { next.insert(provider) } else { next.remove(provider) }
        guard !next.isEmpty else { bannerError = "Phải bật ít nhất một nhà cung cấp."; return }
        enabledProviders = next
        try? db.setSetting(key: "enabled_providers", value: WorkerProvider.allCases.filter { next.contains($0) }.map(\.rawValue).joined(separator: ","))
        guard !enabled, let fallback = WorkerProvider.allCases.first(where: { next.contains($0) }) else { return }
        let model = models(for: fallback).first?.id ?? ""
        var moved: [String] = []
        if defaultAIProvider == provider { defaultAIProvider = fallback; defaultAIModel = model; moved.append("AI mặc định") }
        if defaultProposerProvider == provider { defaultProposerProvider = fallback; defaultProposerModel = model; moved.append("Đề xuất") }
        if defaultCriticProvider == provider { defaultCriticProvider = fallback; defaultCriticModel = model; moved.append("Phản biện") }
        if defaultWorkerProvider == provider { defaultWorkerProvider = fallback; defaultWorkerModel = model; moved.append("Worker Code") }
        if !moved.isEmpty {
            saveModelSettings()
            bannerSuccess = "Đã tắt \(provider.displayName). Chuyển \(moved.joined(separator: ", ")) sang \(fallback.displayName) · \(models(for: fallback).first?.label ?? model)."
        }
    }

    func saveScanThresholds() {
        try? db.setSetting(key: "scan_min_turns", value: String(scanMinTurns))
        try? db.setSetting(key: "scan_min_issues", value: String(scanMinIssues))
    }

    // MARK: - Read-only database

    func diagnoseDB() {
        guard let project = selectedProject, !dbSetupBusy else { return }
        dbSetupBusy = true
        let pathsCopy = paths, repo = project.repoPath
        Task.detached(priority: .userInitiated) {
            let steps = SoulDBSetup.diagnose(paths: pathsCopy, repoPath: repo)
            await MainActor.run { self.dbSetupSteps = steps; self.dbSetupBusy = false }
        }
    }

    func createReadOnlyAccount() {
        guard let project = selectedProject, !dbSetupBusy else { return }
        dbSetupBusy = true
        let pathsCopy = paths, repo = project.repoPath
        Task.detached(priority: .userInitiated) {
            let result = Result { try SoulDBSetup.createReadOnlyAccount(paths: pathsCopy, repoPath: repo) }
            let steps = SoulDBSetup.diagnose(paths: pathsCopy, repoPath: repo)
            await MainActor.run {
                self.dbSetupBusy = false
                self.dbSetupSteps = steps
                switch result {
                case .success(let m): self.bannerSuccess = m; self.refreshAll()
                case .failure(let e): self.bannerError = e.localizedDescription
                }
            }
        }
    }

    // MARK: - «Quét dữ liệu sử dụng»

    func startUsageScan(from: Date, to: Date) {
        guard !scanning else { return }
        scanning = true
        scanError = nil
        usageScan = nil
        usageReview = nil
        scanStep = 0
        let pathsCopy = paths
        Task.detached(priority: .userInitiated) {
            let started = Date()
            let result = Result {
                try SoulMySQLClient.scanUsage(paths: pathsCopy, from: from, to: to) { step in
                    Task { @MainActor in self.scanStep = step }
                }
            }
            // Let the animation read: a scan that took 0.2 s still shows its steps for a moment.
            let elapsed = Date().timeIntervalSince(started)
            if elapsed < 1.6 { try? await Task.sleep(nanoseconds: UInt64((1.6 - elapsed) * 1_000_000_000)) }
            await MainActor.run {
                self.scanning = false
                switch result {
                case .success(let scan): self.usageScan = scan; self.scanStep = SoulMySQLClient.scanSteps.count
                case .failure(let e): self.scanError = e.localizedDescription; self.scanStep = -1
                }
            }
        }
    }

    /// «Vòng nhận xét cải tiến»: one read-only call to the chosen model with the digest the owner has seen.
    func runUsageReview(scan: UsageScan, digest: String, provider: WorkerProvider, model: String, effort: WorkerEffort?) {
        guard let project = selectedProject, !usageReviewRunning else { return }
        if askApproval(project: project, models: [(provider, model)], retry: { [weak self] in
            self?.runUsageReview(scan: scan, digest: digest, provider: provider, model: model, effort: effort)
        }) { return }
        let f = DateFormatter()
        f.dateFormat = "dd/MM"
        guard let item = createItem(
            title: "Nhận xét dữ liệu dùng thật \(f.string(from: scan.from))–\(f.string(from: scan.to))",
            summary: "Vòng nhận xét cải tiến trên \(scan.turns.count) lượt chat thật (\(scan.issues.count) lượt có vấn đề), model \(provider.displayName) · \(model).",
            kind: .data
        ) else { return }
        let gates = LevelTracking.parseGates(levelsMarkdown: evolution?.levelsMarkdown ?? "")
        let prompt = UsageReview.prompt(digest: digest, gates: gates, level: evolution?.level ?? 3)
        beginRun(["diagnose": (provider, model, effort?.rawValue)], itemId: item.id)
        usageReviewRunning = true
        isBusy = true
        busyMessage = "Vòng nhận xét cải tiến: \(provider.displayName) · \(model) đang đọc \(scan.turns.count) lượt chat…"
        let pathsCopy = paths, dbRef = db
        Task.detached(priority: .userInitiated) {
            do {
                let res = try WorkerAdapter.run(
                    paths: pathsCopy, db: dbRef, project: project, item: item, role: .diagnose, provider: provider, model: model,
                    effort: effort?.rawValue, brief: prompt, cwd: project.repoPath
                ) { logPath in Task { @MainActor in self.startLiveLogPolling(path: logPath) } }
                let proposals = UsageReview.parseProposals(res.text)
                await MainActor.run {
                    self.isBusy = false
                    self.busyMessage = ""
                    self.usageReviewRunning = false
                    self.usageReview = UsageReviewResult(itemId: item.id, ok: res.ok, commentary: UsageReview.commentary(res.text), proposals: proposals, raw: res.text)
                    if res.ok, proposals.isEmpty { self.bannerError = "Model trả lời nhưng không có danh sách đề xuất đọc được. Xem toàn văn trong cửa sổ quét." }
                    self.refreshAll()
                }
            } catch {
                await MainActor.run {
                    self.usageReviewRunning = false
                    self.isBusy = false
                    self.busyMessage = ""
                    self.reportRunError(error)
                    self.refreshAll()
                }
            }
        }
    }

    /// Proposals the owner ticked become items of the current round, each with its evidence turns.
    func createItems(from proposals: [UsageProposal], scan: UsageScan?) {
        var created = 0
        for p in proposals {
            let evidence = p.evidence.compactMap { id in scan?.turns.first { $0.id == id } }.map { t in
                "- Lượt \(t.id): Sếp: \(String(t.input.prefix(200))) → Soul: \(String(t.output.prefix(200)))\(t.issueLabels.isEmpty ? "" : " (\(t.issueLabels.joined(separator: ", ")))")"
            }
            let summary = """
            **Vấn đề:** \(p.problem)

            **Hướng sửa:** \(p.fix)

            **Cửa:** \(p.gate)

            **Bằng chứng (lượt chat thật):**
            \(evidence.isEmpty ? p.evidence.map { "- Lượt \($0)" }.joined(separator: "\n") : evidence.joined(separator: "\n"))
            """
            if createItem(title: p.title, summary: summary, kind: p.itemKind) != nil { created += 1 }
        }
        bannerSuccess = "Đã tạo \(created) mục cải tiến cho Vòng \(currentCycleNumber) từ dữ liệu dùng thật."
    }

    // MARK: - Re-testing gates on Soul's real model

    static let gateTestPrefix = "Đo lại cửa: "

    /// One item per request («Đo lại cửa: Ký ức động, Bộ 20 việc đơn · gpt-6-luna»), then the usual confirmation sheet.
    func prepareGateTest(gateNames: [String], soulModel: String) {
        guard let project = selectedProject else { return }
        let suites = gateNames.compactMap(LevelTracking.testSuite(forGate:))
        guard !suites.isEmpty else { bannerError = "Chưa chọn cửa nào có bộ đo."; return }
        let title = Self.gateTestPrefix + gateNames.joined(separator: ", ") + " · " + soulModel
        // Reuse a ticket for the same gates and model that was never measured (a plan opened and not confirmed).
        let unused = selectedProjectItems.first { i in
            i.title == title && (i.state == .draft || i.state == .failed) && ((try? db.listMeasurements(itemId: i.id)) ?? []).isEmpty
        }
        guard let item = unused ?? createItem(
            title: title,
            summary: "Đo lại trên `main` bằng model thật của Soul (\(soulModel)) cho các cửa: \(gateNames.joined(separator: ", ")). Bộ đo: \(suites.joined(separator: ", ")).",
            kind: .eval
        ) else { return }
        round.prepare(project: project, item: item, phase: "before",
                      requests: suites.map { SuiteRequest(suiteId: $0) }, allowUnknownOwner: false, soulModel: soulModel)
    }

    /// Newest re-test of each gate, from the measurements of the «Đo lại cửa» items.
    func reloadGateResults() {
        let gates = evolution?.level3Gates.map(\.name) ?? []
        let items = selectedProjectItems.filter { $0.title.hasPrefix(Self.gateTestPrefix) }
        var runs: [BaseSuiteRun] = []
        for item in items { runs += (try? db.listMeasurements(itemId: item.id)) ?? [] }
        var out: [String: GateResult] = [:]
        for gate in gates {
            guard let suite = LevelTracking.testSuite(forGate: gate),
                  let run = runs.filter({ $0.suite == suite }).max(by: { $0.recordedAt < $1.recordedAt }) else { continue }
            out[gate] = GateResult(run: run, verdict: LevelTracking.verdict(gateName: gate, run: run))
        }
        gateResults = out
    }


    // MARK: - Cost per ticket

    /// AI calls of one ticket (recorded) plus the call running now if it belongs to it.
    func aiCost(itemId: Int64) -> Double {
        (jobsByItem[itemId] ?? []).reduce(0) { $0 + $1.costUSD } + (activeItemId == itemId ? liveRunCost : 0)
    }

    /// AI calls plus measurements on Soul's real model (priced as input tokens: a lower bound).
    func ticketCost(itemId: Int64) -> Double { aiCost(itemId: itemId) + (measureCostByItem[itemId] ?? 0) }

    /// The ticket running now: a CLI call or a measurement.
    var runningTicket: ImprovementItem? {
        guard let id = activeItemId ?? round.runningItemId else { return nil }
        return allItems.first { $0.id == id }
    }

    // MARK: - Banner «Xem» and deleting a ticket

    func notify(_ message: String, item: Int64?) {
        bannerSuccess = message
        bannerItemId = item
    }

    /// «Xem»: opens the ticket and hides the message.
    func openBannerItem() {
        guard let id = bannerItemId else { return }
        destination = .improvement
        focusItemId = id
        bannerSuccess = nil
        bannerError = nil
        bannerItemId = nil
    }

    /// The owner confirmed in the UI. A worktree the lab made for this ticket is removed with it; one it adopted is left alone.
    func deleteItem(_ item: ImprovementItem) {
        guard let project = selectedProject else { return }
        do {
            if let wt = item.worktreePath, !engine.isAdoptedWorktree(item), FileManager.default.fileExists(atPath: wt) {
                try? GitInspector.removeWorktree(repoPath: project.repoPath, worktreePath: wt, branchName: item.branch)
            }
            try db.deleteItem(id: item.id)
            bannerSuccess = "Đã xoá mục #\(item.id): \(item.title)"
            refreshAll()
        } catch {
            bannerError = error.localizedDescription
        }
    }

    // MARK: - Report after a measurement («AI tổng kết»)

    func runMeasurementReport(item: ImprovementItem, runs: [BaseSuiteRun], provider: WorkerProvider, model: String, effort: WorkerEffort?) {
        guard let project = selectedProject, !reportRunning.contains(item.id), !runs.isEmpty else { return }
        if askApproval(project: project, models: [(provider, model)], retry: { [weak self] in
            self?.runMeasurementReport(item: item, runs: runs, provider: provider, model: model, effort: effort)
        }) { return }
        reportRunning.insert(item.id)
        let suites = round.suites
        let gates = LevelTracking.parseGates(levelsMarkdown: evolution?.levelsMarkdown ?? "")
        let level = evolution?.level ?? 3
        var previous: [BaseSuiteRun] = []
        for other in selectedProjectItems where other.id != item.id { previous += (try? db.listMeasurements(itemId: other.id)) ?? [] }
        let pathsCopy = paths, dbRef = db, prices = priceBook
        beginRun(["diagnose": (provider, model, effort?.rawValue)], itemId: item.id)
        Task.detached(priority: .userInitiated) {
            let prompt = MeasurementReport.prompt(item: item, runs: runs, previous: previous, suites: suites, gates: gates, level: level)
            let result = Result {
                try WorkerAdapter.run(paths: pathsCopy, db: dbRef, project: project, item: item, role: .diagnose, provider: provider,
                                      model: model, effort: effort?.rawValue, brief: prompt, cwd: project.repoPath) { log in
                    Task { @MainActor in self.startLiveLogPolling(path: log) }
                }
            }
            await MainActor.run {
                self.reportRunning.remove(item.id)
                self.activeItemId = nil
                switch result {
                case .success(let res) where res.ok:
                    let record = MeasurementReportRecord(
                        provider: provider.rawValue, model: model, createdAt: ISO8601DateFormatter().string(from: Date()), text: res.text,
                        proposals: UsageReview.parseProposals(res.text),
                        costUSD: prices.cost(model: model, usage: TokenUsage(input: res.tokensIn, output: res.tokensOut)) ?? 0
                    )
                    try? MeasurementReport.save(db: dbRef, projectId: project.id, itemId: item.id, record)
                    self.notify("Đã có báo cáo tổng kết lượt đo của #\(item.id).", item: item.id)
                case .success(let res):
                    self.bannerError = "AI tổng kết trả lời lỗi: \(String(res.text.prefix(200)))"
                    self.bannerItemId = item.id
                case .failure(let e):
                    self.reportRunError(e)
                }
                self.refreshAll()
            }
        }
    }

    // MARK: - Worktrees

    func reloadWorktrees() {
        guard let project = selectedProject else { return }
        let items = selectedProjectItems
        Task.detached(priority: .utility) {
            var states = WorktreeOps.states(repoPath: project.repoPath, defaultBranch: project.defaultBranch)
            for i in states.indices { states[i].itemId = items.first { $0.worktreePath == states[i].path }?.id }
            let result = states
            await MainActor.run { self.worktreeStates = result }
        }
    }

    /// One ticket per worktree («Worktree <branch>»): reviews and «Làm tiếp» of that worktree are its jobs, with its own cost.
    private func worktreeTicket(_ state: WorktreeState) -> ImprovementItem? {
        if let id = state.itemId, let item = allItems.first(where: { $0.id == id }) { return item }
        if let item = selectedProjectItems.first(where: { $0.title == "Worktree \(state.branch)" && !$0.state.isTerminal }) { return item }
        return createItem(title: "Worktree \(state.branch)", summary: "Worktree có sẵn `\(state.path)` (nhánh `\(state.branch)`).", kind: .fix)
    }

    /// «Xem tình trạng» / before «Xoá»: one read-only call in the worktree. For a deletion the owner decides after reading it.
    func reviewWorktree(_ state: WorktreeState, purpose: WorktreeOps.ReviewPurpose, provider: WorkerProvider, model: String, effort: WorkerEffort?) {
        guard let project = selectedProject, !worktreeBusy.contains(state.path) else { return }
        if askApproval(project: project, models: [(provider, model)], retry: { [weak self] in
            self?.reviewWorktree(state, purpose: purpose, provider: provider, model: model, effort: effort)
        }) { return }
        guard let ticket = worktreeTicket(state) else { return }
        worktreeBusy.insert(state.path)
        beginRun(["diagnose": (provider, model, effort?.rawValue)], itemId: ticket.id)
        let pathsCopy = paths, dbRef = db
        Task.detached(priority: .userInitiated) {
            let facts = WorktreeOps.facts(repoPath: project.repoPath, defaultBranch: project.defaultBranch, state: state)
            let result = Result {
                try WorkerAdapter.run(paths: pathsCopy, db: dbRef, project: project, item: ticket, role: .diagnose, provider: provider,
                                      model: model, effort: effort?.rawValue, brief: WorktreeOps.reviewPrompt(facts: facts, purpose: purpose), cwd: state.path) { log in
                    Task { @MainActor in self.startLiveLogPolling(path: log) }
                }
            }
            await MainActor.run {
                self.worktreeBusy.remove(state.path)
                self.activeItemId = nil
                switch result {
                case .success(let res):
                    self.worktreeReports[state.path] = WorktreeReport(text: res.text, advice: WorktreeOps.advice(from: res.text),
                                                                     model: "\(provider.displayName) · \(model)", ok: res.ok, forDelete: purpose == .delete)
                    if purpose == .delete, res.ok { self.pendingWorktreeDelete = state }
                case .failure(let e):
                    self.reportRunError(e)
                }
                self.refreshAll()
            }
        }
    }

    /// «Làm tiếp»: the owner's instruction becomes the approved plan of the worktree's ticket, then Code runs in that worktree.
    func continueWorktree(_ state: WorktreeState, instruction: String, provider: WorkerProvider, model: String, effort: WorkerEffort) {
        guard let project = selectedProject else { return }
        if askApproval(project: project, models: [(provider, model)], retry: { [weak self] in
            self?.continueWorktree(state, instruction: instruction, provider: provider, model: model, effort: effort)
        }) { return }
        do {
            let existing = worktreeTicket(state)
            let (item, plan) = try engine.adoptWorktree(project: project, state: state, instruction: instruction, existing: existing)
            refreshAll()
            executeItemAsync(item: item, plan: plan, provider: provider, model: model, effort: effort)
        } catch {
            bannerError = error.localizedDescription
        }
    }

    /// The owner's decision after reading the model's report.
    func deleteWorktree(_ state: WorktreeState, discardChanges: Bool, deleteBranch: Bool) {
        guard let project = selectedProject else { return }
        pendingWorktreeDelete = nil
        do {
            try WorktreeOps.remove(repoPath: project.repoPath, state: state, discardChanges: discardChanges, deleteBranch: deleteBranch, forceBranch: !state.merged)
            worktreeReports[state.path] = nil
            bannerSuccess = "Đã xoá worktree \(state.branch)\(deleteBranch ? " và nhánh" : ", giữ nhánh")."
        } catch {
            bannerError = error.localizedDescription
        }
        refreshAll()
    }

}

enum ModelCheckState: Equatable {
    case checking
    case ok(String)
    case failed(String)

    var isOK: Bool { if case .ok = self { return true } else { return false } }
}

enum AppearanceMode: String {
    case light, dark, system

    var next: AppearanceMode {
        switch self {
        case .light: return .dark
        case .dark: return .system
        case .system: return .light
        }
    }

    var label: String {
        switch self {
        case .light: return "Sáng"
        case .dark: return "Tối"
        case .system: return "Hệ thống"
        }
    }

    var icon: String {
        switch self {
        case .light: return "sun.max.fill"
        case .dark: return "moon.stars.fill"
        case .system: return "circle.lefthalf.filled"
        }
    }
}

struct WorktreeReport {
    let text: String
    let advice: String?
    let model: String
    let ok: Bool
    let forDelete: Bool
}

struct UsageReviewResult {
    let itemId: Int64
    let ok: Bool
    let commentary: String
    let proposals: [UsageProposal]
    let raw: String
}

struct GateResult {
    let run: BaseSuiteRun
    let verdict: GateVerdict
}

/// A run held back by the ask_first data policy until the owner answers.
struct PolicyApproval: Identifiable {
    let id = UUID()
    let projectId: String
    let provider: WorkerProvider
    let model: String
    let modelLabel: String
    let retry: () -> Void
}