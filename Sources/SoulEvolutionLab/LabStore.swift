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
    @Published var isDarkMode: Bool = true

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
    @Published var bannerError: String?
    @Published var bannerSuccess: String?

    // Cost of the round (prices from codex-server models.json), the running call, the owner's pause, data-policy questions.
    @Published var priceBook: PriceBook = .empty
    @Published var roundJobs: [JobRecord] = []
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

        if let dark = database.getSetting(key: "ui_dark_mode") {
            self.isDarkMode = dark != "false"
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
        }
        round.onChange = { [weak self] in self?.refreshAll() }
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
        isDarkMode.toggle()
        try? db.setSetting(key: "ui_dark_mode", value: isDarkMode ? "true" : "false")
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
                self.reloadRoundCost()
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
        beginRun(["propose": (proposerProvider, proposerModel, proposerEffort.rawValue), "synthesise": (proposerProvider, proposerModel, proposerEffort.rawValue), "critique": (criticProvider, criticModel, criticEffort.rawValue)])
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
        beginRun(["implement": (provider, model, effort.rawValue)])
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
        beginRun(["implement": (provider, model, effort.rawValue)])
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
        beginRun(["review": (provider, model, provider == .agy ? nil : effort?.rawValue)])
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
        if !isRunningSomething { liveRunUsage = .zero }   // the finished call is in the job table now
        let ids = Set(currentRoundItems.map(\.id))
        roundJobs = ((try? db.listJobs(projectId: selectedProjectId, limit: 2000)) ?? []).filter { ids.contains($0.itemId) }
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
    var isRunningSomething: Bool { isBusy || round.running }

    func beginRun(_ roles: [String: (WorkerProvider, String, String?)]) {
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
        let roleName = ["propose": "Đề xuất", "critique": "Phản biện", "synthesise": "Tổng hợp", "implement": "Code", "review": "Review"][role] ?? role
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
}

enum ModelCheckState: Equatable {
    case checking
    case ok(String)
    case failed(String)

    var isOK: Bool { if case .ok = self { return true } else { return false } }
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
