import Combine
import Foundation
import SoulLabKit
import SwiftUI

enum SidebarDestination: Hashable {
    case home           // Nhà: mọi project của sếp, giai đoạn vòng đời, đang chạy hay không, việc nên làm hôm nay
    case operate        // Vận hành & Phát hành của project đang chọn: chạy/tắt, sức khỏe, phát hành, quay lại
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

    @Published var destination: SidebarDestination = .overview {
        didSet { if destination != oldValue { TweakCenter.shared.note("Mở màn \(TweakCenter.screenName(destination))") } }
    }
    /// Light / Dark / Hệ thống (follows macOS).
    @Published var appearance: AppearanceMode = .system
    var preferredScheme: ColorScheme? {
        switch appearance {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }

    /// Ticket each message belongs to: that banner then has «Xem». The error and the success message can show together,
    /// so each keeps its own ticket (#44: «Xem» on one must not open the other's ticket). Cleared whenever its message changes.
    @Published var bannerErrorItemId: Int64?
    @Published var bannerSuccessItemId: Int64?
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
    /// Plan file of a project without the evolution plugin (ROADMAP.md, docs/PLAN.md…); nil when it has none.
    @Published var roadmap: ProjectRoadmap?
    /// Commits of the selected project, newest first («Hành trình» of a project without the evolution plugin).
    @Published var repoHistory: [GitHistoryEntry] = []
    /// Every AI job of the selected project (the «Hành trình» cost view); `jobs` keeps only the latest 50.
    @Published var projectJobs: [JobRecord] = []
    /// «Hiểu dự án» (Tổng quan of a project without the evolution plugin): repo scan, AI profile, questions, command trials.
    @Published var repoScan: RepoScan?
    @Published var projectProfile: ProjectProfileRecord?
    @Published var profileRunning = false
    @Published var projectQA: [ProjectQA] = []
    @Published var qaRunning = false
    /// Verify-command trials by command text: nil while running.
    @Published var verifyTrials: [String: VerifyTrialResult?] = [:]
    @Published var dbBundle: SoulDBBundle?
    @Published var memoryReviews: [Int64: MemoryReview] = [:]
    @Published var jobs: [JobRecord] = []
    /// Gates, measurement plans and evidence of the improvement round (see RoundStore). Reasons Merge is locked come from
    /// `round.gates`, computed off the main thread (they ask git for the worktree HEAD); a view body must never start a subprocess.
    let round: RoundStore
    /// The projects' life outside the improvement loop: portfolio, running services, releases, births (see EcosystemStore).
    let eco: EcosystemStore

    // Live streaming log & Canary test results (v1.3)
    @Published var activeLogPath: String?
    @Published var liveLogText: String = ""
    /// What the owner wrote for a ticket's next step (adjust the plan, approve with an order, command the code): kept per ticket,
    /// also across restarts, and cleared when the step that used it starts. The history keeps it word for word.
    @Published private(set) var ownerNotes: [Int64: String] = [:]
    /// Last time the followed log grew: a long silence while the lab is busy is shown in the log drawer.
    @Published var liveLogChangedAt = Date()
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

    /// The selected project's files are being read for the first time: its screens show moving placeholders.
    @Published var projectLoading = false
    @Published var isStopped: Bool = false
    @Published var isBusy: Bool = false
    /// What the running action is doing right now; every step of a multi-step run replaces it (owner 02/12/2026: a log that
    /// says «xong» while the lab still works must not leave the owner guessing).
    @Published var busyMessage: String = "" { didSet { if busyMessage != oldValue { busyMessageSince = Date() } } }
    @Published private(set) var busyMessageSince = Date()
    // A message that names a ticket («… #6 …») gets «Xem» (owner 02/12/2026: every message about a ticket can open it).
    @Published var bannerError: String? {
        didSet {
            if bannerError != oldValue { bannerErrorItemId = ticketId(in: bannerError) }
            if let e = bannerError, e != oldValue { TweakCenter.shared.note("Lỗi hiện ra: \(e)") }
        }
    }
    @Published var bannerSuccess: String? { didSet { if bannerSuccess != oldValue { bannerSuccessItemId = ticketId(in: bannerSuccess); bannerSuccessTab = nil } } }
    /// The tab «Xem» on the success message opens, when the message says it (`notify(_:item:tab:)`); else it is guessed from
    /// the words (always, for an error). Cleared with the ticket whenever the message changes.
    @Published var bannerSuccessTab: TicketTab?
    /// The tab «Xem» opens in the ticket.
    @Published var focusTab: TicketTab?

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
    @Published var worktreeSizes: [String: Int64] = [:]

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

    /// What the AI that writes code may do beyond editing its worktree (Settings): ask the owner each time, or everything with a log.
    @Published var workerPermissionMode: WorkerPermissionMode = .default

    // Read-only database: setup steps (Settings) and «Quét dữ liệu sử dụng».
    @Published var dbSetupSteps: [SetupStep] = []
    @Published var dbSetupBusy = false
    /// Turns the owner left out of review rounds (clicked on in the scan); remembered across scans.
    @Published var excludedTurns: Set<Int64> = []
    @Published var turnDetails: [Int64: TurnDetail] = [:]
    @Published var turnDetailErrors: [Int64: String] = [:]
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
        self.eco = EcosystemStore(db: database, paths: paths)

        // For screenshots: SOUL_LAB_START=improvement|settings|journey opens that tab first.
        switch ProcessInfo.processInfo.environment["SOUL_LAB_START"] {
        case "home", "newproject", "idea": self.destination = .home
        case "operate": self.destination = .operate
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

        self.workerPermissionMode = WorkerPermissionMode.load(database)
        if let raw = database.getSetting(key: "enabled_providers") {
            let set = Set(raw.split(separator: ",").compactMap { WorkerProvider(rawValue: String($0)) })
            if !set.isEmpty { self.enabledProviders = set }
        }
        if let raw = database.getSetting(key: "worktree_reports"),
           let saved = try? JSONDecoder().decode([String: WorktreeReport].self, from: Data(raw.utf8)) {
            worktreeReports = saved
        }
        if let raw = database.getSetting(key: "owner_notes"), let saved = try? JSONDecoder().decode([Int64: String].self, from: Data(raw.utf8)) {
            self.ownerNotes = saved
        }
        if let raw = database.getSetting(key: "scan_excluded_turns"), let ids = try? JSONDecoder().decode([Int64].self, from: Data(raw.utf8)) {
            self.excludedTurns = Set(ids)
        }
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
        // For screenshots: SOUL_LAB_PROJECT=<id> opens that project first.
        if let id = ProcessInfo.processInfo.environment["SOUL_LAB_PROJECT"], projects.contains(where: { $0.id == id }) {
            self.selectedProjectId = id
        }
        // For screenshots: SOUL_LAB_ITEM=<ticket id> opens that ticket in the improvement tab.
        if let raw = ProcessInfo.processInfo.environment["SOUL_LAB_ITEM"], let itemId = Int64(raw) {
            self.destination = .improvement
            self.focusItemId = itemId
            // SOUL_LAB_TAB=codeReview|diff|… opens that tab of the ticket.
            self.focusTab = ProcessInfo.processInfo.environment["SOUL_LAB_TAB"].flatMap(TicketTab.init(rawValue:))
        }
        self.allItems = (try? database.listItems()) ?? []

        RoundTrailCache.shared.onChange = { [weak self] in self?.objectWillChange.send() }
        round.report = { [weak self] error, success in
            guard let self else { return }
            // The ticket of the run goes with the message it reports, not with the other one still on screen (#44).
            let id = self.round.lastItemId
            if let error {
                if self.pauseRequested {
                    self.pauseRequested = false
                    self.bannerSuccess = "Đã tạm dừng lượt đo. Bấm đo lại để chạy tiếp (các phần đã đo xong được giữ)."
                    self.bannerSuccessItemId = id ?? self.bannerSuccessItemId
                } else {
                    self.bannerError = error
                    self.bannerErrorItemId = id ?? self.bannerErrorItemId
                }
            }
            if let success {
                self.bannerSuccess = success
                self.bannerSuccessItemId = id ?? self.bannerSuccessItemId
            }
            if error != nil || success != nil { self.round.lastItemId = nil }
        }
        // Views read `store.round.…` (progress, countdown, running ticket): forward the round's changes so they redraw.
        round.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        round.onChange = { [weak self] in self?.refreshAll() }
        round.onEnded = { [weak self] item in self?.removeExpectationSuite(item: item) }
        round.onMeasured = { [weak self] item, runs, choice in
            guard let self, let choice else { return }
            self.runMeasurementReport(item: item, runs: runs, provider: choice.provider, model: choice.model, effort: choice.effort)
        }
        round.onLogPath = { [weak self] path in self?.startLiveLogPolling(path: path) }

        eco.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        eco.setBusy = { [weak self] message in
            self?.isBusy = message != nil
            self?.busyMessage = message ?? ""
        }
        eco.followLog = { [weak self] path in self?.startLiveLogPolling(path: path) }
        eco.labChanged = { [weak self] in
            self?.refreshAll()
            self?.refreshEcosystem()
        }
        eco.notify = { [weak self] success, error in
            if let success { self?.bannerSuccess = success }
            if let error { self?.bannerError = error }
        }

        SlotsModel.shared.db = database
        TweakCenter.shared.attach(self)
        // AI calls that belong to no ticket used to lose their record (and their cost): read them back from their logs, once.
        if !PreviewGuard.isPreview {
            let pathsCopy = paths
            Task.detached(priority: .utility) {
                let n = JobBackfill.recoverTicketlessJobs(db: database, paths: pathsCopy)
                if n > 0 { await MainActor.run { self.refreshAll() } }
            }
        }

        let interrupted = eng.recoverInterruptedItems()
        if !interrupted.isEmpty {
            bannerError = "Lần trước My Lab tắt giữa chừng: " + interrupted.map { "#\($0.id) (\($0.state.label))" }.joined(separator: ", ")
                + " chuyển sang Lỗi. Mở ticket để chạy lại bước đó."
        }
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

    func saveModelSettings(quiet: Bool = false) {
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
            if !quiet { bannerSuccess = "Đã lưu cấu hình AI Model & Effort mặc định." }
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
        GitInspector.invalidateHeadCache()
        RoundTrailCache.shared.invalidate()
        isStopped = paths.isStopped
        projects = (try? db.listProjects()) ?? []
        allItems = (try? db.listItems()) ?? []
        jobs = (try? db.listJobs(projectId: selectedProjectId)) ?? []
        projectJobs = (try? db.listJobs(projectId: selectedProjectId, limit: 5000)) ?? []
        projectProfile = ProjectProfileRecord.latest(db: db, projectId: selectedProjectId)
        projectQA = ProjectQA.all(db: db, projectId: selectedProjectId)
        memoryReviews = (try? db.listMemoryReviews(projectId: selectedProjectId)) ?? [:]
        variantReviews = (try? db.listVariantReviews(projectId: selectedProjectId)) ?? [:]

        guard let project = selectedProject else { return }
        if gitStatus == nil { projectLoading = true }   // first load of this project: the screens show placeholders
        reloadRoundCost()   // job costs are stored in the lab database: show them now, not after the slow CLI probes
        reloadWorktrees()
        let repoPath = project.repoPath
        let branch = project.defaultBranch
        let hasEvo = project.hasEvolutionPlugin
        let pathsCopy = paths
        let projectId = project.id
        round.refresh(project: project, items: allItems)

        Task.detached(priority: .userInitiated) {
            let git = GitInspector.inspect(repoPath: repoPath)
            let plan = hasEvo ? nil : ProjectRoadmap.load(repoPath: repoPath)
            let scan = hasEvo ? nil : RepoScan.scan(repoPath: repoPath)
            let history = hasEvo ? [] : GitInspector.history(repoPath: repoPath)
            let evo = hasEvo ? SoulEvolutionParser.loadSnapshot(repoPath: repoPath) : nil
            let decs = hasEvo ? SoulEvolutionParser.loadDecisions(repoPath: repoPath, defaultBranch: branch) : []
            let logs = hasEvo ? SoulEvolutionParser.loadLeadLog(repoPath: repoPath, limit: 12) : []
            let vars = hasEvo ? SoulEvolutionParser.loadVariants(repoPath: repoPath) : []
            // What is read from files is on screen now; Soul's database and the CLI probes (seconds each) follow when they
            // answer, instead of holding the whole page back (owner 03/12/2026: the page stayed empty for too long).
            await MainActor.run {
                guard self.selectedProjectId == projectId else { return }
                self.gitStatus = git
                self.roadmap = plan
                self.repoScan = scan
                self.repoHistory = history
                self.evolution = evo
                self.decisions = decs
                self.leadLogEntries = logs
                self.variants = vars
                self.projectLoading = false
            }
            let bundle = hasEvo ? SoulMySQLClient.loadBundle(paths: pathsCopy) : nil
            await MainActor.run {
                guard self.selectedProjectId == projectId else { return }
                self.dbBundle = bundle
            }
            let cProbe = WorkerAdapter.probe(.claude)
            let aProbe = WorkerAdapter.probe(.agy)
            let cModels = WorkerAdapter.listModels(for: .claude)
            let aModels = WorkerAdapter.listModels(for: .agy)
            let xProbe = WorkerAdapter.probe(.codex)
            let xModels = WorkerAdapter.listModels(for: .codex)
            let prices = PriceBook.load(paths: pathsCopy)
            let soulModels = SoulModelCatalog.options(repoPath: repoPath, paths: pathsCopy)

            await MainActor.run {
                // The owner may have picked another project while this one was loading.
                guard self.selectedProjectId == projectId else { return }
                self.gitStatus = git
                self.roadmap = plan
                self.repoScan = scan
                self.repoHistory = history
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
        guard id != selectedProjectId else { return refreshAll() }
        TweakCenter.shared.note("Chọn project \(id)")
        selectedProjectId = id
        // Data of the previous project must not show under the new one while it loads.
        gitStatus = nil
        roadmap = nil
        repoHistory = []
        repoScan = nil
        verifyTrials = [:]
        evolution = nil
        refreshAll()
    }

    /// Drag in the sidebar: moves `id` by `steps` places in the list (not saved until `saveProjectOrder`).
    func shiftProject(_ id: String, by steps: Int) -> Int {
        guard let from = projects.firstIndex(where: { $0.id == id }) else { return 0 }
        let to = min(max(from + steps, 0), projects.count - 1)
        guard to != from else { return 0 }
        projects.insert(projects.remove(at: from), at: to)
        return to - from
    }

    /// The list order becomes the priorities 1…n.
    func saveProjectOrder() {
        do {
            for i in projects.indices where projects[i].priority != i + 1 {
                projects[i].priority = i + 1
                try db.upsertProject(projects[i])
            }
        } catch {
            bannerError = error.localizedDescription
        }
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
            notify("Đã tạo mục #\(item.id): \(item.title)", item: item.id, tab: .overview)
            return item
        } catch {
            bannerError = error.localizedDescription
            return nil
        }
    }

    /// Reads every repo of the workspace again (git, Dev Hub, containers) for the «Nhà» screen.
    func refreshEcosystem() {
        let known = (try? db.listProjects()) ?? projects
        var waiting: [String: Int] = [:]
        for item in ((try? db.listItems()) ?? allItems) where item.state.needsOwnerAttention { waiting[item.projectId, default: 0] += 1 }
        eco.refresh(labProjects: known, waitingByProject: waiting)
    }

    func ownerNote(_ itemId: Int64) -> String { ownerNotes[itemId] ?? "" }

    func setOwnerNote(_ itemId: Int64, _ text: String) {
        if text.isEmpty { ownerNotes.removeValue(forKey: itemId) } else { ownerNotes[itemId] = text }
        if let data = try? JSONEncoder().encode(ownerNotes) { try? db.setSetting(key: "owner_notes", value: String(decoding: data, as: UTF8.self)) }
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
        criticEffort: WorkerEffort,
        ownerNote: String = ""
    ) {
        guard let project = selectedProject else { return }
        let models = mode == .threeRound ? [(proposerProvider, proposerModel), (criticProvider, criticModel)] : [(proposerProvider, proposerModel)]
        if askApproval(project: project, models: models, retry: { [weak self] in
            self?.runPlanAsync(item: item, packet: packet, packetContent: packetContent, mode: mode, proposerProvider: proposerProvider, proposerModel: proposerModel, proposerEffort: proposerEffort, criticProvider: criticProvider, criticModel: criticModel, criticEffort: criticEffort, ownerNote: ownerNote)
        }) { return }
        beginRun(["propose": (proposerProvider, proposerModel, proposerEffort.rawValue), "synthesise": (proposerProvider, proposerModel, proposerEffort.rawValue), "critique": (criticProvider, criticModel, criticEffort.rawValue)], itemId: item.id)
        isBusy = true
        busyMessage = "Đang lập kế hoạch cho \(item.cycleLabel) #\(item.id) (\(mode.label))..."
        bannerError = nil
        setOwnerNote(item.id, "")   // the note is in the packet the owner just approved

        let engineRef = engine
        Task.detached(priority: .userInitiated) {
            do {
                let plan = try engineRef.runPlanning(
                    project: project, item: item, packet: packet, packetContent: packetContent,
                    mode: mode, proposerProvider: proposerProvider, proposerModel: proposerModel, proposerEffort: proposerEffort.rawValue,
                    criticProvider: criticProvider, criticModel: criticModel, criticEffort: criticEffort.rawValue,
                    ownerNote: ownerNote,
                    onLogPathReady: { logPath in
                        Task { @MainActor in self.startLiveLogPolling(path: logPath) }
                    },
                    onStep: { text in
                        Task { @MainActor in self.busyMessage = "Lập kế hoạch #\(item.id) · \(text)" }
                    }
                )
                await MainActor.run {
                    self.isBusy = false
                    self.busyMessage = ""
                    self.notify("Thẻ kế hoạch v\(plan.version) cho \(item.cycleLabel) #\(item.id) đã sẵn sàng chờ duyệt.", item: item.id, tab: .overview)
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

    /// Approving with a note keeps it for the coder: it stays in the ticket's box until «Ra lệnh code» sends it.
    func approvePlan(item: ImprovementItem, plan: PlanRecord) {
        TweakCenter.shared.note("Duyệt kế hoạch #\(item.id)")
        do {
            try engine.approvePlan(item: item, plan: plan, ownerNote: ownerNote(item.id))
            // «Xem» leads to the ticket's overview: the decision box on top holds «Ra lệnh code vòng 1» (#44).
            notify("Đã duyệt kế hoạch v\(plan.version) cho \(item.cycleLabel) #\(item.id)."
                   + (ownerNote(item.id).isEmpty ? "" : " Lời sếp dặn sẽ đi cùng lệnh code."), item: item.id, tab: .overview)
            refreshAll()
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func executeItemAsync(item: ImprovementItem, plan: PlanRecord, provider: WorkerProvider, model: String, effort: WorkerEffort, ownerNote: String? = nil) {
        guard let project = selectedProject else { return }
        let note = (ownerNote ?? self.ownerNote(item.id)).trimmingCharacters(in: .whitespacesAndNewlines)
        if askApproval(project: project, models: [(provider, model)], retry: { [weak self] in
            self?.executeItemAsync(item: item, plan: plan, provider: provider, model: model, effort: effort, ownerNote: note)
        }) { return }
        beginRun(["implement": (provider, model, effort.rawValue)], itemId: item.id)
        isBusy = true
        busyMessage = "Đang chạy \(provider.displayName)/\(model) (\(effort.label)) trong worktree cho \(item.cycleLabel) #\(item.id)..."
        bannerError = nil
        setOwnerNote(item.id, "")   // sent with this command; the history keeps it

        let engineRef = engine
        Task.detached(priority: .userInitiated) {
            do {
                let card = try engineRef.executeAndMeasure(
                    project: project, item: item, plan: plan, workerProvider: provider, workerModel: model, workerEffort: effort.rawValue,
                    ownerNote: note,
                    onLogPathReady: { logPath in Task { @MainActor in self.startLiveLogPolling(path: logPath) } },
                    onStep: { text in Task { @MainActor in self.busyMessage = "#\(item.id) vòng 1 · \(text)" } }
                )
                await MainActor.run {
                    self.isBusy = false
                    self.busyMessage = ""
                    self.notify("Code xong vòng 1 của #\(item.id) (\(card.verdict == "offer" ? "có thay đổi, review tự chạy" : card.reasons)).", item: item.id, tab: .codeReview)
                    self.refreshAll()
                    self.afterCode(itemId: item.id, coder: (provider, model))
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
        busyMessage = "Đang code vòng \(item.subRound + 2) bằng \(provider.displayName)/\(model) cho #\(item.id)..."
        bannerError = nil

        let engineRef = engine
        Task.detached(priority: .userInitiated) {
            do {
                let card = try engineRef.reworkAndMeasure(
                    project: project, item: item, plan: plan, feedback: feedback, workerProvider: provider, workerModel: model, workerEffort: effort.rawValue,
                    onLogPathReady: { logPath in Task { @MainActor in
                        // The ticket is back at «working» before the worker starts: show it at step 3 while the round
                        // codes, not the last round's review until the run ends (#44).
                        self.allItems = (try? self.db.listItems()) ?? self.allItems
                        self.startLiveLogPolling(path: logPath)
                    } },
                    onStep: { text in Task { @MainActor in self.busyMessage = "#\(item.id) vòng \(item.subRound + 2) · \(text)" } }
                )
                await MainActor.run {
                    self.isBusy = false
                    self.busyMessage = ""
                    self.notify("Code xong vòng \(item.subRound + 2) của #\(item.id) (\(card.verdict == "offer" ? "có thay đổi, review tự chạy" : card.reasons)).", item: item.id, tab: .codeReview)
                    self.refreshAll()
                    self.afterCode(itemId: item.id, coder: (provider, model))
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
        TweakCenter.shared.note("Gộp ticket #\(item.id)")
        guard let project = selectedProject else { return }
        do {
            let commit = try engine.mergeItem(project: project, item: item, card: card)
            let tick = engine.tickPlanAfterMerge(project: project, item: item)
            bannerSuccess = "Đã Merge mục #\(item.id) vào \(project.defaultBranch) (\(commit))."
                + (tick.map { " Đã tick \($0.ticked) việc trong \($0.file); việc «sếp dùng thử» để sếp tick." } ?? "")
            refreshAll()
            // A ticket of the lab itself: the app in use must be the merged code, as after «Áp dụng» of «Sửa My Lab».
            TweakCenter.shared.rebuildAfterOwnMerge(project: project, itemId: item.id)
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func discardItem(item: ImprovementItem, card: ResultCard?) {
        TweakCenter.shared.note("Bỏ ticket #\(item.id)")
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
        liveLogChangedAt = Date()
        logPollTask?.cancel()
        logPollTask = Task {
            while !Task.isCancelled {
                if let text = try? String(contentsOfFile: path, encoding: .utf8) {
                    let shown = URL(fileURLWithPath: path).lastPathComponent.hasPrefix("job-") ? WorkerAdapter.readableLog(text) : text
                    let trimmed = shown.count > 12_000 ? String(shown.suffix(12_000)) : shown
                    if trimmed != self.liveLogText {
                        self.liveLogText = trimmed
                        self.liveLogChangedAt = Date()
                    }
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
            title: "Cập nhật docs/evolution/state.md từ Lab (Đợt \(currentCycleNumber))",
            summary: "Theo L8, xuất cập nhật state.md qua nhánh worktree và nút Merge (không ghi thẳng main).\n\nCác ticket đã giải quyết gần đây:\n\(lines.isEmpty ? "(Chưa có vòng nào chốt trong Lab)" : lines)",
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
                    self.notify("Review độc lập #\(item.id) xong (phán quyết: \(review.verdict)).", item: item.id, tab: .codeReview)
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

    // MARK: - One ticket until it is solved (owner 02/12/2026): code → review → (owner approves another round | owner approves → Merge)

    /// The reviewer the owner last picked for tickets, else the critic role of Settings.
    var ticketReviewer: (provider: WorkerProvider, model: String, effort: WorkerEffort) {
        if let c = rememberedChoice("ticket.review") { return (c.provider, c.model, c.effort ?? .medium) }
        return (defaultCriticProvider, defaultCriticModel, defaultCriticEffort)
    }

    /// Whether the independent review runs by itself after each code round (default on).
    var autoReviewOn: Bool {
        get { db.getSetting(key: "auto_review") != "false" }
        set { try? db.setSetting(key: "auto_review", value: newValue ? "true" : "false") }
    }

    /// Right after a code round: the independent review runs by itself (not when the diff is empty, nor with the coder's own model).
    func autoReview(itemId: Int64, coder: (WorkerProvider, String)?) {
        if TweakFlags.on("t19"), !autoReviewOn { return }
        guard let item = try? db.getItem(id: itemId), item.state == .resultReady,
              let card = try? db.latestResultCard(itemId: itemId), card.diffStat != "(không có thay đổi)" else { return }
        let r = ticketReviewer
        if let coder, coder.0 == r.provider, coder.1 == r.model {
            bannerError = "Chưa review #\(itemId): người review (\(r.model)) trùng model vừa code. Chọn model review khác trong ticket."
            return
        }
        runReviewAsync(item: item, plan: try? db.latestPlan(itemId: itemId), card: card, provider: r.provider, model: r.model,
                       effort: r.provider == .agy ? nil : r.effort)
    }

    // MARK: - Tests of every code round (owner 02/12/2026): PHPUnit → real-model test (plan approved once per ticket) → review

    /// What runs now for a ticket after its code («Đang chạy PHPUnit…»), shown in «Sếp cần quyết».
    @Published var pipelineStep: [Int64: String] = [:]

    func testPlan(itemId: Int64) -> TicketTestPlan? { TicketTestPlans.current(db: db, itemId: itemId) }

    /// The suites a ticket is measured with by default: its own (plan meta), else the base suite.
    func defaultTestSuites(item: ImprovementItem) -> [String] {
        let own = RoundLedger(db: db).planMeta(itemId: item.id)?.ownSuites ?? []
        let known = Set(round.suites.map(\.id))
        let picked = own.filter { known.contains($0) }
        return picked.isEmpty ? (known.contains("base-suite-v1") ? ["base-suite-v1"] : []) : picked
    }

    /// The owner approves the ticket's test plan once; the «before» code on main is measured now (what is not measured yet at
    /// main's current commit), and a round already waiting is tested and reviewed.
    func approveTestPlan(item: ImprovementItem, plan: TicketTestPlan) {
        guard let project = selectedProject else { return }
        guard !plan.isEmpty else { bannerError = "Chọn ít nhất một bộ đo hoặc kỳ vọng."; return }
        guard !plan.expectations || plan.judgeModel != plan.soulModel else { bannerError = "Người chấm phải khác model của Soul."; return }
        do {
            try TicketTestPlans.save(db: db, projectId: project.id, itemId: item.id, plan)
        } catch {
            bannerError = error.localizedDescription
            return
        }
        notify("Đã duyệt kế hoạch test cho #\(item.id): \(plan.line). Đang đo bản trước sửa trên main.", item: item.id, tab: .measure)
        pipelineStep[item.id] = "Đang đo bản trước sửa (main) bằng model thật…"
        runTicketTests(item: item, phase: "before") { [weak self] _ in
            guard let self else { return }
            self.pipelineStep[item.id] = nil
            if let fresh = try? self.db.getItem(id: item.id), fresh.state == .resultReady { self.afterCode(itemId: item.id, coder: nil) }
        }
    }

    /// «Đổi»: the plan is withdrawn; the next approval is a new one.
    func withdrawTestPlan(item: ImprovementItem) {
        guard let project = selectedProject else { return }
        try? TicketTestPlans.save(db: db, projectId: project.id, itemId: item.id, nil)
        objectWillChange.send()
    }

    /// After every code round: the project's test command (Soul: PHPUnit in a throwaway container), then — Soul only — the approved
    /// real-model test of the new code, then the independent review (which reads both). Without an approved plan the review runs after the tests.
    func afterCode(itemId: Int64, coder: (WorkerProvider, String)?) {
        guard let project = selectedProject, let item = try? db.getItem(id: itemId), item.state == .resultReady,
              let card = try? db.latestResultCard(itemId: itemId), card.diffStat != "(không có thay đổi)" else { return }
        let testCommand = engine.roundConfig(for: project).testCommand
        let hasTestCommand = !testCommand.isEmpty
        let label = RoundConfig.testLabel(project: project, command: testCommand)
        pipelineStep[itemId] = hasTestCommand ? "Đang chạy \(label) trên worktree\(project.hasEvolutionPlugin ? " (container tạm)" : "")…" : nil
        let engineRef = engine
        Task.detached(priority: .userInitiated) {
            var err: String?
            if hasTestCommand {
                do { _ = try engineRef.runProjectTests(project: project, item: item) } catch { err = error.localizedDescription }
            }
            let failure = err
            await MainActor.run {
                if let failure { self.bannerError = "\(label) #\(itemId): \(failure)" }
                self.refreshAll()
                guard self.testPlan(itemId: itemId) != nil else {
                    self.pipelineStep[itemId] = nil
                    self.autoReview(itemId: itemId, coder: coder)
                    return
                }
                self.pipelineStep[itemId] = "Đang test bản sau sửa bằng model thật…"
                self.runTicketTests(item: item, phase: "after") { _ in
                    self.pipelineStep[itemId] = nil
                    self.autoReview(itemId: itemId, coder: coder)
                }
            }
        }
    }

    /// The approved plan in one phase: the suites without a judge, then the expectation re-test with the judge.
    /// «before» skips what main's current commit already has.
    func runTicketTests(item: ImprovementItem, phase: String, completion: @escaping (Bool) -> Void) {
        guard let project = selectedProject, let plan = testPlan(itemId: item.id) else { completion(false); return }
        let measured = (try? db.listMeasurements(itemId: item.id)) ?? []
        let mainHead = GitInspector.refCommit(repoPath: project.repoPath, ref: project.defaultBranch)
        func done(_ suite: String) -> Bool {
            phase == "before" && measured.contains { $0.suite == suite && $0.phase == "before" && GateEvaluator.sameCommit($0.commit, mainHead) }
        }
        let suites = plan.suites.filter { !done($0) }.map { SuiteRequest(suiteId: $0) }
        let expect: () -> Void = { [weak self] in
            guard let self else { return }
            let suite = Expectations.suiteId(itemId: item.id)
            guard plan.expectations, !done(suite), let spec = self.expectationSpec(itemId: item.id), !spec.activeTests.isEmpty else { completion(true); return }
            do {
                try self.writeExpectationSuite(item: item, project: project, spec: spec)
            } catch {
                self.bannerError = error.localizedDescription
                completion(false)
                return
            }
            self.round.runApproved(project: project, item: item, phase: phase, requests: [SuiteRequest(suiteId: suite)],
                                   soulModel: plan.soulModel, judgeModel: plan.judgeModel, completion: completion)
        }
        if suites.isEmpty { expect(); return }
        round.runApproved(project: project, item: item, phase: phase, requests: suites, soulModel: plan.soulModel, judgeModel: nil) { ok in
            if ok { expect() } else { completion(false) }
        }
    }

    private func writeExpectationSuite(item: ImprovementItem, project: Project, spec: ExpectationSpec) throws {
        let base = (project.repoPath as NSString).appendingPathComponent("eval/base-suite-v1.json")
        guard let baseData = FileManager.default.contents(atPath: base) else { throw SoulDBError("Không thấy \(base) để lấy fixture.") }
        let data = try Expectations.buildSuite(itemId: item.id, title: item.title, spec: spec, baseSuite: baseData)
        try Expectations.writeSuite(data, itemId: item.id, roots: expectationRoots(item, project: project), repoPath: project.repoPath)
    }

    /// What the lab measured on one code of a ticket: PHPUnit, each suite after (vs before), the expectation re-test.
    func roundTestLines(item: ImprovementItem, commit: String?) -> [(text: String, ok: Bool?)] {
        guard let commit, !commit.isEmpty else { return [] }
        var out: [(text: String, ok: Bool?)] = []
        if let t = RoundLedger(db: db).evidence(itemId: item.id, type: "tests").last(where: { GateEvaluator.sameCommit($0.commit, commit) }) {
            let label = selectedProject.map { RoundConfig.testLabel(project: $0, command: engine.roundConfig(for: $0).testCommand) } ?? "Test"
            out.append(("\(label): \(t.summary)", t.status == .ok))
        }
        let runs = (try? db.listMeasurements(itemId: item.id)) ?? []
        let after = runs.filter { $0.phase == "after" && GateEvaluator.sameCommit($0.commit, commit) }
        let expectSuite = Expectations.suiteId(itemId: item.id)
        for suite in Set(after.map(\.suite)).sorted() {
            guard let a = after.filter({ $0.suite == suite }).max(by: { $0.recordedAt < $1.recordedAt }) else { continue }
            let b = runs.filter { $0.suite == suite && $0.phase == "before" }.max { $0.recordedAt < $1.recordedAt }
            if suite == expectSuite, let spec = expectationSpec(itemId: item.id) {
                let v = Expectations.verdicts(run: a, spec: spec)
                let marks = spec.activeTests.map { Expectations.meets($0, spec: spec, verdict: v[Expectations.taskId($0)]) }
                let passed = marks.filter { $0 == true }.count
                let before = b.map { run -> String in
                    let bv = Expectations.verdicts(run: run, spec: spec)
                    let n = spec.activeTests.filter { Expectations.meets($0, spec: spec, verdict: bv[Expectations.taskId($0)]) == true }.count
                    return " (trước \(n)/\(spec.activeTests.count))"
                } ?? ""
                out.append(("Kỳ vọng trên tin nhắn thật: \(passed)/\(spec.activeTests.count) tin đạt\(before)", passed == spec.activeTests.count))
            } else {
                let before = b.map { " (trước \($0.score)/\($0.total))" } ?? ""
                out.append(("\(suite): \(a.score)/\(a.total)\(before)", b.map { a.score >= $0.score } ?? nil))
            }
        }
        return out
    }

    /// One line per finding: the owner keeps it to fix («Sửa») or leaves it aside with a reason («Bỏ qua»).
    func setFindingChoice(item: ImprovementItem, finding: ReviewFinding, fix: Bool, reason: String = "") {
        guard let project = selectedProject else { return }
        round.disposition(project: project, item: item, findingId: finding.id, fix ? .open : .rejected,
                          reason: fix ? "" : (reason.isEmpty ? "Sếp bỏ qua." : reason))
        objectWillChange.send()
    }

    /// «Duyệt làm vòng tiếp»: the next code round fixes what the reviewer raised (plus the owner's notes); the review runs again after.
    func approveNextRound(item: ImprovementItem, notes: String, provider: WorkerProvider, model: String, effort: WorkerEffort) {
        guard let plan = try? db.latestPlan(itemId: item.id) else { bannerError = "Ticket chưa có kế hoạch."; return }
        let review = (try? db.listReviews(itemId: item.id))?.last
        let open = review.map { r in RoundLedger(db: db).findings(itemId: item.id).filter { $0.reviewId == r.id && $0.disposition == .open } } ?? []
        var feedback = "Sếp duyệt làm vòng tiếp."
        if let review {
            feedback += open.isEmpty
                ? "\n\nReview gần nhất (\(review.provider)/\(review.model), phán quyết \(review.verdict)):\n\(review.text)"
                : "\n\nSửa các phát hiện sếp giữ lại của người review (\(review.provider)/\(review.model)); các ý sếp bỏ qua thì không đụng:\n"
                    + RoundHistory.reworkPoints(open)
        }
        let n = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { feedback += "\n\nÝ của sếp:\n\(n)" }
        reworkItemAsync(item: item, plan: plan, feedback: feedback, provider: provider, model: model, effort: effort)
    }

    /// «Duyệt xong»: Merge. When the reviewer accepted the current code, what is still open of that review is closed with the
    /// owner's decision; the other Merge gates apply as always.
    func approveDone(item: ImprovementItem, card: ResultCard) {
        guard let project = selectedProject else { return }
        if let review = (try? db.listReviews(itemId: item.id))?.last, review.verdict == "accept" {
            let ledger = RoundLedger(db: db)
            for f in ledger.findings(itemId: item.id) where f.reviewId == review.id && f.disposition == .open {
                try? ledger.setDisposition(projectId: project.id, itemId: item.id, findingId: f.id, .rejected,
                                           reason: "Sếp duyệt xong: người review đã accept, không sửa thêm.")
            }
        }
        mergeItem(item: item, card: card)
        refreshAll()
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
    func setWorkerPermissionMode(_ mode: WorkerPermissionMode) {
        workerPermissionMode = mode
        try? db.setSetting(key: WorkerPermissionMode.settingKey, value: mode.rawValue)
    }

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

    // MARK: - Turns left out of the review round, and «Xem đủ»

    func setExcluded(_ ids: [Int64], excluded: Bool) {
        if excluded { excludedTurns.formUnion(ids) } else { excludedTurns.subtract(ids) }
        if let data = try? JSONEncoder().encode(excludedTurns.sorted()) { try? db.setSetting(key: "scan_excluded_turns", value: String(decoding: data, as: UTF8.self)) }
    }

    func toggleExcluded(_ id: Int64) { setExcluded([id], excluded: !excludedTurns.contains(id)) }

    func loadTurnDetail(_ id: Int64) {
        guard turnDetails[id] == nil else { return }
        turnDetailErrors[id] = nil
        let pathsCopy = paths
        Task.detached(priority: .userInitiated) {
            let result = Result { try SoulMySQLClient.turnDetail(paths: pathsCopy, turnId: id) }
            await MainActor.run {
                switch result {
                case .success(let d): self.turnDetails[id] = d
                case .failure(let e): self.turnDetailErrors[id] = e.localizedDescription
                }
            }
        }
    }

    // MARK: - Remembered model choices (owner 02/12/2026: a model picked somewhere stays picked there)

    private struct RememberedChoice: Codable {
        let provider: String
        let model: String
        let effort: String?
    }

    /// The provider · model · effort last picked in one place of the app (`key`, e.g. «worktree»), if any.
    func rememberedChoice(_ key: String) -> (provider: WorkerProvider, model: String, effort: WorkerEffort?)? {
        guard let raw = db.getSetting(key: "model_choice." + key),
              let c = try? JSONDecoder().decode(RememberedChoice.self, from: Data(raw.utf8)),
              let p = WorkerProvider(rawValue: c.provider), !c.model.isEmpty else { return nil }
        return (p, c.model, c.effort.flatMap(WorkerEffort.init(rawValue:)))
    }

    func rememberChoice(_ key: String, provider: WorkerProvider, model: String, effort: WorkerEffort?) {
        guard !model.isEmpty, let data = try? JSONEncoder().encode(RememberedChoice(provider: provider.rawValue, model: model, effort: effort?.rawValue)) else { return }
        try? db.setSetting(key: "model_choice." + key, value: String(decoding: data, as: UTF8.self))
    }

    /// A plain model id picked in one place (Soul's model, the judge).
    func rememberedModel(_ key: String) -> String? {
        db.getSetting(key: "model_pick." + key).flatMap { $0.isEmpty ? nil : $0 }
    }

    func rememberModel(_ key: String, _ model: String) {
        guard !model.isEmpty else { return }
        try? db.setSetting(key: "model_pick." + key, value: model)
    }

    // MARK: - «Test lại kỳ vọng»

    func expectationSpec(itemId: Int64) -> ExpectationSpec? { Expectations.spec(db: db, itemId: itemId) }

    private func expectationRoots(_ item: ImprovementItem, project: Project) -> [String] {
        [project.repoPath] + (item.worktreePath.map { [$0] } ?? [])
    }

    /// Writes the ticket's temporary suite, then opens the usual measurement confirmation (cost, owner not chatting).
    /// The file is removed when the measurement ends or the plan is dropped.
    func prepareExpectationTest(item: ImprovementItem, phase: String, soulModel: String, judgeModel: String) {
        guard let project = selectedProject, let spec = expectationSpec(itemId: item.id) else { return }
        guard !spec.activeTests.isEmpty else { bannerError = "Ticket không còn tin nhắn nào để test lại."; return }
        guard soulModel != judgeModel else { bannerError = "Người chấm phải khác model trả lời của Soul."; return }
        do {
            let base = (project.repoPath as NSString).appendingPathComponent("eval/base-suite-v1.json")
            guard let baseData = FileManager.default.contents(atPath: base) else { throw SoulDBError("Không thấy \(base) để lấy fixture.") }
            let data = try Expectations.buildSuite(itemId: item.id, title: item.title, spec: spec, baseSuite: baseData)
            try Expectations.writeSuite(data, itemId: item.id, roots: expectationRoots(item, project: project), repoPath: project.repoPath)
            round.prepare(project: project, item: item, phase: phase, requests: [SuiteRequest(suiteId: Expectations.suiteId(itemId: item.id))],
                          allowUnknownOwner: false, soulModel: soulModel, judgeModel: judgeModel)
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func removeExpectationSuite(item: ImprovementItem) {
        guard let project = selectedProject else { return }
        Expectations.removeSuite(itemId: item.id, roots: expectationRoots(item, project: project))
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
    /// Owner 02/12/2026: the proposals picked in a review round go into ONE ticket (one worktree, one plan, one measurement),
    /// each proposal an issue V1, V2… with its own expectations. `separate` keeps the old way: one ticket per proposal.
    func createItems(from proposals: [UsageProposal], scan: UsageScan?, separate: Bool = false) {
        guard !proposals.isEmpty else { return }
        let iso = ISO8601DateFormatter()
        func issue(_ p: UsageProposal) -> TicketIssue {
            let notes = p.evidence.compactMap { id in scan?.turns.first { $0.id == id } }.map { t in
                "- Lượt \(t.id): Sếp: \(String(t.input.prefix(200))) → Soul: \(String(t.output.prefix(200)))\(t.issueLabels.isEmpty ? "" : " (\(t.issueLabels.joined(separator: ", ")))")"
            }
            return TicketIssue(title: p.title, problem: p.problem, fix: p.fix, gate: p.gate, kind: p.kind, evidence: p.evidence,
                               evidenceNotes: notes, expectations: p.expectations)
        }
        // The messages to send again: the evidence turns the owner kept, each with up to 2 earlier messages of the same conversation.
        func tests(_ issues: [TicketIssue]) -> [ExpectationTest] {
            guard let scan else { return [] }
            var seen = Set<Int64>()
            return issues.filter { !$0.expectations.isEmpty }.flatMap(\.evidence).compactMap { id in
                guard !excludedTurns.contains(id), seen.insert(id).inserted, let t = scan.turns.first(where: { $0.id == id }) else { return nil }
                let ctx = scan.turns.filter { $0.conversationId == t.conversationId && $0.conversationId != 0 && $0.id < t.id }.suffix(2).map(\.input)
                return ExpectationTest(turnId: t.id, context: Array(ctx), input: t.input, oldAnswer: t.output, at: t.createdAt.map { iso.string(from: $0) } ?? "")
            }.sorted { $0.turnId < $1.turnId }
        }
        let groups: [[TicketIssue]] = separate ? proposals.map { [issue($0)] } : [proposals.map(issue)]
        var made: [ImprovementItem] = []
        for g in groups {
            guard let item = makeIssueTicket(g, tests: tests(g), title: g.count == 1 ? g[0].title : nil) else { continue }
            made.append(item)
        }
        if separate || made.count != 1 {
            bannerSuccess = "Đã tạo \(made.count) ticket từ dữ liệu dùng thật."
        } else if let one = made.first {
            notify("Đã tạo ticket #\(one.id) gồm \(proposals.count) vấn đề: một worktree, một lần lập kế hoạch và đo.", item: one.id, tab: .overview)
            focusItemId = one.id
        }
    }

    /// One ticket holding the given issues: description from the issues, kind «Năng lực» if any issue is one, spec saved.
    @discardableResult
    func makeIssueTicket(_ issues: [TicketIssue], tests: [ExpectationTest], title: String? = nil, note: String? = nil) -> ImprovementItem? {
        guard let project = selectedProject, !issues.isEmpty else { return nil }
        let kind: ItemKind = issues.contains { $0.itemKind == .capability } ? .capability : issues[0].itemKind
        let name = title ?? "\(issues.count) vấn đề: " + issues.map(\.title).joined(separator: " · ")
        let summary = TicketIssue.summary(issues) + (note.map { "\n\n_\($0)_" } ?? "")
        guard let item = createItem(title: String(name.prefix(160)), summary: summary, kind: kind) else { return nil }
        let expectations = issues.count == 1 ? issues[0].expectations : []
        try? Expectations.save(db: db, projectId: project.id, itemId: item.id, ExpectationSpec(expectations: expectations, tests: tests, issues: issues))
        return item
    }

    /// Issues of a ticket, read from its spec (a ticket made by hand is one issue: its title and description).
    func issues(of item: ImprovementItem) -> (issues: [TicketIssue], tests: [ExpectationTest]) {
        if let spec = expectationSpec(itemId: item.id) {
            if !spec.issues.isEmpty { return (spec.issues, spec.tests) }
            return ([TicketIssue(title: item.title, problem: item.summary, kind: item.kind.rawValue, evidence: spec.tests.map(\.turnId),
                                 expectations: spec.expectations)], spec.tests)
        }
        return ([TicketIssue(title: item.title, problem: item.summary, kind: item.kind.rawValue)], [])
    }

    /// «Tách ra ticket sau»: the issue leaves this ticket (its gate no longer counts it) and becomes a draft ticket of its own.
    func moveIssueToLater(item: ImprovementItem, number: Int) {
        guard let project = selectedProject, var spec = expectationSpec(itemId: item.id), number >= 1, number <= spec.issues.count else { return }
        guard spec.issues.filter(\.active).count > 1 else { bannerError = "Ticket chỉ còn một vấn đề: không tách được."; return }
        var issue = spec.issues[number - 1]
        guard issue.active else { return }
        let tests = spec.tests.filter { issue.evidence.contains($0.turnId) }
        issue.movedTo = nil
        guard let later = makeIssueTicket([issue], tests: tests, title: issue.title, note: "Tách từ ticket #\(item.id) (V\(number)).") else { return }
        spec.issues[number - 1].movedTo = later.id
        do {
            try Expectations.save(db: db, projectId: project.id, itemId: item.id, spec)
            try db.updateItemSummary(id: item.id, summary: TicketIssue.summary(spec.issues))
            try db.addEvent(projectId: project.id, itemId: item.id, from: item.state.rawValue, to: item.state.rawValue, actor: "owner",
                            note: "Tách V\(number) “\(issue.title)” sang ticket #\(later.id)")
        } catch {
            bannerError = error.localizedDescription
        }
        refreshAll()
        notify("Đã tách V\(number) sang ticket nháp #\(later.id). Cổng “Kỳ vọng” của #\(item.id) không tính vấn đề này nữa.", item: later.id, tab: .overview)
    }

    /// A draft can be merged into another ticket only before it has a worktree or a measurement.
    func canMergeDraft(_ item: ImprovementItem) -> Bool {
        (item.state == .draft || item.state == .failed) && item.worktreePath == nil
            && ((try? db.listMeasurements(itemId: item.id)) ?? []).isEmpty && !item.title.hasPrefix(Self.gateTestPrefix)
    }

    /// «Gộp các ticket nháp»: one new ticket with all their issues; the old ones are closed with a note, never deleted.
    func mergeDraftItems(_ ids: [Int64]) {
        guard let project = selectedProject else { return }
        let items = ids.compactMap { id in selectedProjectItems.first { $0.id == id } }.filter(canMergeDraft).sorted { $0.id < $1.id }
        guard items.count >= 2 else { bannerError = "Chọn ít nhất 2 ticket nháp chưa có worktree."; return }
        var issues: [TicketIssue] = []
        var tests: [ExpectationTest] = []
        for item in items {
            let parts = self.issues(of: item)
            issues += parts.issues.filter(\.active)
            for t in parts.tests where !tests.contains(where: { $0.turnId == t.turnId }) { tests.append(t) }
        }
        let from = items.map { "#\($0.id)" }.joined(separator: ", ")
        guard let merged = makeIssueTicket(issues, tests: tests.sorted { $0.turnId < $1.turnId }, note: "Gộp từ \(from).") else { return }
        for item in items {
            for ev in (try? db.listEvidence(itemId: item.id)) ?? [] {
                try? db.addEvidence(projectId: project.id, itemId: merged.id, ref: ev.ref, type: ev.type, snapshotText: ev.snapshotText)
            }
            try? db.transitionItem(id: item.id, to: .cancelled, actor: "lab", note: "Đã gộp vào ticket #\(merged.id)")
        }
        refreshAll()
        focusItemId = merged.id
        notify("Đã gộp \(items.count) ticket nháp (\(from)) thành #\(merged.id) gồm \(issues.count) vấn đề.", item: merged.id, tab: .overview)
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

    /// The first «#id» of a message that is a ticket of the lab.
    private func ticketId(in message: String?) -> Int64? {
        guard let m = message, let r = m.range(of: #"#(\d+)"#, options: .regularExpression),
              let id = Int64(m[r].dropFirst()), allItems.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    /// A success message about a ticket; `tab` is where «Xem» leads (nil = guessed from the words, then the ticket's step).
    func notify(_ message: String, item: Int64?, tab: TicketTab? = nil) {
        bannerSuccess = message
        bannerSuccessItemId = item
        bannerSuccessTab = tab
    }

    /// «Xem» on the error (`error: true`) or the success message: opens that message's own ticket (in its own project) at
    /// the tab the message is about, and hides that message only.
    func openBannerItem(error: Bool) {
        if error {
            guard let id = bannerErrorItemId else { return }
            let tab = TicketNavigation.bannerTab(explicit: nil, message: bannerError)
            bannerError = nil
            openItem(id, tab: tab)
        } else {
            guard let id = bannerSuccessItemId else { return }
            let tab = TicketNavigation.bannerTab(explicit: bannerSuccessTab, message: bannerSuccess)
            bannerSuccess = nil
            openItem(id, tab: tab)
        }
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
                    self.notify("Đã có báo cáo tổng kết lượt đo của #\(item.id).", item: item.id, tab: .measure)
                case .success(let res):
                    self.bannerError = "AI tổng kết trả lời lỗi: \(String(res.text.prefix(200)))"
                    self.bannerErrorItemId = item.id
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
            await MainActor.run {
                self.worktreeStates = result
                if result.contains(where: { self.worktreeSizes[$0.path] == nil }) { self.reloadWorktreeSizes(onlyMissing: true) }
            }
        }
    }

    /// Disk space of the main folder and of each worktree, measured in the background (`du`).
    func reloadWorktreeSizes(onlyMissing: Bool = false) {
        let paths = worktreeStates.map(\.path).filter { !onlyMissing || worktreeSizes[$0] == nil }
        Task.detached(priority: .background) {
            for p in paths {
                guard let size = WorktreeOps.diskBytes(path: p) else { continue }
                await MainActor.run { self.worktreeSizes[p] = size }
            }
        }
    }

    private func saveWorktreeReports() {
        if let data = try? JSONEncoder().encode(worktreeReports) { try? db.setSetting(key: "worktree_reports", value: String(decoding: data, as: UTF8.self)) }
    }

    /// «Xem tình trạng» (owner 02/12/2026: no ticket for it): one read-only call in the worktree; the model analyses it and
    /// advises what to do next. The analysis and its cost are kept with the worktree.
    func reviewWorktree(_ state: WorktreeState, provider: WorkerProvider, model: String, effort: WorkerEffort?) {
        guard let project = selectedProject, !worktreeBusy.contains(state.path) else { return }
        if askApproval(project: project, models: [(provider, model)], retry: { [weak self] in
            self?.reviewWorktree(state, provider: provider, model: model, effort: effort)
        }) { return }
        // Not a ticket: the CLI call needs an item only to name its log; nothing is stored under id 0.
        let probe = ImprovementItem(id: 0, projectId: project.id, slug: "worktree", title: "Worktree \(state.branch)", summary: "", kind: .fix,
                                    state: .draft, createdAt: "", updatedAt: "")
        worktreeBusy.insert(state.path)
        beginRun(["diagnose": (provider, model, effort?.rawValue)], itemId: nil)
        let pathsCopy = paths, dbRef = db
        Task.detached(priority: .userInitiated) {
            let facts = WorktreeOps.facts(repoPath: project.repoPath, defaultBranch: project.defaultBranch, state: state)
            let result = Result {
                try WorkerAdapter.run(paths: pathsCopy, db: dbRef, project: project, item: probe, role: .diagnose, provider: provider,
                                      model: model, effort: effort?.rawValue, brief: WorktreeOps.reviewPrompt(facts: facts), cwd: state.path) { log in
                    Task { @MainActor in self.startLiveLogPolling(path: log) }
                }
            }
            await MainActor.run {
                self.worktreeBusy.remove(state.path)
                switch result {
                case .success(let res):
                    self.worktreeReports[state.path] = WorktreeReport(text: res.text, advice: WorktreeOps.advice(from: res.text),
                                                                     model: "\(provider.displayName) · \(model)", ok: res.ok,
                                                                     nextInstruction: WorktreeOps.nextInstruction(from: res.text),
                                                                     costUSD: res.costUSD, at: ISO8601DateFormatter().string(from: Date()))
                    self.saveWorktreeReports()
                case .failure(let e):
                    self.reportRunError(e)
                }
                self.refreshAll()
            }
        }
    }

    /// «Làm tiếp» (owner 02/12/2026): no instruction to type. The model reads the worktree, finishes what is left, and the result
    /// (worker report, result card, independent review) shows in the worktree's ticket.
    func continueWorktree(_ state: WorktreeState, provider: WorkerProvider, model: String, effort: WorkerEffort) {
        guard let project = selectedProject else { return }
        if askApproval(project: project, models: [(provider, model)], retry: { [weak self] in
            self?.continueWorktree(state, provider: provider, model: model, effort: effort)
        }) { return }
        let analysis = worktreeReports[state.path]
        var instruction = """
        Sếp bấm “Làm tiếp” worktree này. Tự đọc worktree (commit chưa gộp, file chưa commit, kế hoạch / ghi chú nếu có), xác định việc \
        còn dở, làm nốt cho xong và có test. Cuối câu trả lời: báo cáo ngắn cho sếp đã làm gì, còn gì chưa làm được và vì sao.
        """
        if let a = analysis {
            instruction += "\n\nPhân tích gần nhất của \(a.model):\n\(a.text)"
            if let next = a.nextInstruction { instruction += "\n\nLệnh đề xuất: \(next)" }
        }
        if let id = state.itemId { openItem(id, tab: .codeReview) } else { destination = .improvement }
        if let id = state.itemId, let item = allItems.first(where: { $0.id == id }) {
            continueTicket(item, instruction: instruction, provider: provider, model: model, effort: effort)
            return
        }
        do {
            let existing = selectedProjectItems.first { $0.title == "Worktree \(state.branch)" && !$0.state.isTerminal }
            let (item, plan) = try engine.adoptWorktree(project: project, state: state, instruction: instruction, existing: existing)
            focusItemId = item.id
            refreshAll()
            executeItemAsync(item: item, plan: plan, provider: provider, model: model, effort: effort)
        } catch {
            bannerError = error.localizedDescription
        }
    }

    /// «Làm tiếp» on a worktree that belongs to a ticket: the next code round of that ticket.
    /// «Code tiếp» from the phone: code round 1 of an approved plan, or carry on after a failed run, with the default
    /// worker model and the owner's note.
    /// Where the code picker of a ticket keeps the owner's last choice (`ModelPickerRow(remember:)`).
    static let ticketCoderKey = "ticket.code"

    /// The model that codes from the phone: what the ticket's code picker on the Mac shows (its last choice), else the settings
    /// default. Not the model of the ticket's last round: rounds coded with an old default kept the phone on sonnet after the owner
    /// set opus (09/12/2026).
    func ticketCoder(_ item: ImprovementItem? = nil) -> (provider: WorkerProvider, model: String, effort: WorkerEffort) {
        if let c = rememberedChoice(Self.ticketCoderKey), enabledProviders.contains(c.provider) {
            return (c.provider, c.model, c.effort ?? defaultWorkerEffort)
        }
        return (defaultWorkerProvider, defaultWorkerModel, defaultWorkerEffort)
    }

    /// «🤖 Đổi model» on the phone: the same choice as the code picker on the Mac.
    func setTicketCoder(provider: WorkerProvider, model: String, effort: WorkerEffort) {
        rememberChoice(Self.ticketCoderKey, provider: provider, model: model, effort: effort)
    }

    func continueTicketRemotely(_ item: ImprovementItem, coder: (provider: WorkerProvider, model: String, effort: WorkerEffort)? = nil) {
        let coder = coder ?? (defaultWorkerProvider, defaultWorkerModel, defaultWorkerEffort)
        guard let project = projects.first(where: { $0.id == item.projectId }) else { return }
        if selectedProjectId != project.id { selectProject(project.id) }
        var instruction = """
        Sếp bấm «Code tiếp» từ điện thoại. Đọc worktree (commit chưa gộp, file chưa commit, kế hoạch), xác định việc còn dở, \
        làm nốt cho xong và có test. Cuối câu trả lời: báo cáo ngắn cho sếp đã làm gì, còn gì chưa làm được và vì sao.
        """
        let note = ownerNote(item.id).trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { instruction += "\n\nÝ của sếp:\n\(note)" }
        if askApproval(project: project, models: [(coder.provider, coder.model)], retry: { [weak self] in
            self?.continueTicketRemotely(item, coder: coder)
        }) { return }
        continueTicket(item, instruction: instruction, provider: coder.provider, model: coder.model, effort: coder.effort)
        if bannerError == nil, item.state != .planApproved { setOwnerNote(item.id, "") }
    }

    private func continueTicket(_ item: ImprovementItem, instruction: String, provider: WorkerProvider, model: String, effort: WorkerEffort) {
        guard let plan = try? db.latestPlan(itemId: item.id) else { bannerError = "Ticket #\(item.id) chưa có kế hoạch."; return }
        switch item.state {
        case .planApproved:
            executeItemAsync(item: item, plan: plan, provider: provider, model: model, effort: effort)
        case .resultReady:
            reworkItemAsync(item: item, plan: plan, feedback: instruction, provider: provider, model: model, effort: effort)
        case .failed:
            // A worker that failed may still have left work: commit it and make the card, then continue.
            guard let project = selectedProject else { return }
            do {
                _ = try engine.recheckResult(project: project, item: item)
                refreshAll()
                let fresh = (try? db.getItem(id: item.id)) ?? item
                reworkItemAsync(item: fresh, plan: plan, feedback: instruction, provider: provider, model: model, effort: effort)
            } catch {
                bannerError = error.localizedDescription
            }
        default:
            bannerError = "Ticket #\(item.id) đang ở bước “\(item.state.label)”: làm tiếp ngay trong ticket."
        }
    }

    /// «Kiểm lại kết quả»: commits what the worker left in the worktree and makes the result card again, no AI call.
    func recheckResult(item: ImprovementItem) {
        guard let project = selectedProject else { return }
        do {
            let card = try engine.recheckResult(project: project, item: item)
            notify("Đã kiểm lại #\(item.id): \(card.verdict == "offer" ? "có thay đổi, chờ review" : card.reasons).", item: item.id, tab: .codeReview)
            refreshAll()
            afterCode(itemId: item.id, coder: nil)
        } catch {
            bannerError = error.localizedDescription
            refreshAll()
        }
    }

    /// «Xoá» on a worktree: the owner confirms in the sheet (uncommitted files still need an explicit «bỏ»).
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

struct WorktreeReport: Codable {
    let text: String
    let advice: String?
    let model: String
    let ok: Bool
    /// «LỆNH LÀM TIẾP» of the model: what «Làm tiếp» hands to the coder.
    let nextInstruction: String?
    var costUSD: Double = 0
    var at: String = ""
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