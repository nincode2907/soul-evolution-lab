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

    // Live streaming log & Canary test results (v1.3)
    @Published var activeLogPath: String?
    @Published var liveLogText: String = ""
    @Published var canaryResults: [WorkerProvider: CanaryTestResult] = [:]
    private var logPollTask: Task<Void, Never>?

    @Published var claudeProbe: CLIProbeResult?
    @Published var agyProbe: CLIProbeResult?
    @Published var claudeModels: [ModelOption] = []
    @Published var agyModels: [ModelOption] = []

    // Persisted AI default + role model & effort defaults (editable in Settings)
    @Published var defaultAIProvider: WorkerProvider = .claude
    @Published var defaultAIModel: String = "sonnet"
    @Published var defaultAIEffort: WorkerEffort = .medium

    @Published var defaultPlanMode: PlanMode = .threeRound
    @Published var defaultProposerProvider: WorkerProvider = .claude
    @Published var defaultProposerModel: String = "sonnet"
    @Published var defaultProposerEffort: WorkerEffort = .medium
    @Published var defaultCriticProvider: WorkerProvider = .agy
    @Published var defaultCriticModel: String = "gemini-4-neon-high"
    @Published var defaultCriticEffort: WorkerEffort = .high
    @Published var defaultWorkerProvider: WorkerProvider = .claude
    @Published var defaultWorkerModel: String = "sonnet"
    @Published var defaultWorkerEffort: WorkerEffort = .medium

    @Published var isStopped: Bool = false
    @Published var isBusy: Bool = false
    @Published var busyMessage: String = ""
    @Published var bannerError: String?
    @Published var bannerSuccess: String?

    @Published var tokenCap: Int = SoulMySQLClient.defaultTokenCap
    @Published var callCap: Int = SoulMySQLClient.defaultCallCap

    init() {
        let paths = LabPaths()
        self.paths = paths
        try? paths.ensureDirectories()
        let database = try! LabDatabase(path: paths.databaseURL.path)
        try? database.seedDefaultSoulCoreIfNeeded()
        self.db = database
        self.engine = ImprovementEngine(paths: paths, db: database)

        if let dark = database.getSetting(key: "ui_dark_mode") {
            self.isDarkMode = dark != "false"
        }
        if let savedTok = database.getSetting(key: "daily_token_cap").flatMap(Int.init) {
            self.tokenCap = savedTok
        }
        if let savedCalls = database.getSetting(key: "daily_call_cap").flatMap(Int.init) {
            self.callCap = savedCalls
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

        self.isStopped = paths.isStopped
        self.projects = (try? database.listProjects()) ?? []
        if let first = projects.first {
            self.selectedProjectId = first.id
        }
        self.allItems = (try? database.listItems()) ?? []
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
        let repoPath = project.repoPath
        let branch = project.defaultBranch
        let hasEvo = project.hasEvolutionPlugin
        let pathsCopy = paths
        let tCap = tokenCap
        let cCap = callCap

        Task.detached(priority: .userInitiated) {
            let git = GitInspector.inspect(repoPath: repoPath)
            let evo = hasEvo ? SoulEvolutionParser.loadSnapshot(repoPath: repoPath) : nil
            let decs = hasEvo ? SoulEvolutionParser.loadDecisions(repoPath: repoPath, defaultBranch: branch) : []
            let logs = hasEvo ? SoulEvolutionParser.loadLeadLog(repoPath: repoPath, limit: 12) : []
            let vars = hasEvo ? SoulEvolutionParser.loadVariants(repoPath: repoPath) : []
            let bundle = hasEvo ? SoulMySQLClient.loadBundle(paths: pathsCopy, tokenCap: tCap, callCap: cCap) : nil
            let cProbe = WorkerAdapter.probe(.claude)
            let aProbe = WorkerAdapter.probe(.agy)
            let cModels = WorkerAdapter.listModels(for: .claude)
            let aModels = WorkerAdapter.listModels(for: .agy)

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

    func updateBudgetCaps(tokens: Int, calls: Int) {
        do {
            try db.setSetting(key: "daily_token_cap", value: String(tokens))
            try db.setSetting(key: "daily_call_cap", value: String(calls))
            tokenCap = tokens
            callCap = calls
            bannerSuccess = "Đã lưu trần ngày mới trong Lab."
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

    func allowPolicyOnce(projectId: String, provider: WorkerProvider, model: String) {
        do {
            try db.recordPolicyEvent(projectId: projectId, provider: provider.rawValue, model: model, decision: "allow")
            bannerSuccess = "Đã cho phép dự án `\(projectId)` gửi mã tới \(provider.rawValue)/\(model)."
        } catch {
            bannerError = error.localizedDescription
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
        criticEffort: WorkerEffort,
        tokenCap: Int
    ) {
        guard let project = selectedProject else { return }
        isBusy = true
        busyMessage = "Đang lập kế hoạch cho \(item.cycleLabel) #\(item.id) (\(mode.label))..."
        bannerError = nil

        let engineRef = engine
        Task.detached(priority: .userInitiated) {
            do {
                let plan = try engineRef.runPlanning(
                    project: project, item: item, packet: packet, packetContent: packetContent,
                    mode: mode, proposerProvider: proposerProvider, proposerModel: proposerModel, proposerEffort: proposerEffort.rawValue,
                    criticProvider: criticProvider, criticModel: criticModel, criticEffort: criticEffort.rawValue, tokenCap: tokenCap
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
                    self.bannerError = error.localizedDescription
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
                    self.bannerError = error.localizedDescription
                    self.refreshAll()
                }
            }
        }
    }

    func reworkItemAsync(item: ImprovementItem, plan: PlanRecord, feedback: String, provider: WorkerProvider, model: String, effort: WorkerEffort) {
        guard let project = selectedProject else { return }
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
                    self.bannerError = error.localizedDescription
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
                    let tail = text.count > 12_000 ? String(text.suffix(12_000)) : text
                    self.liveLogText = tail
                }
                if !self.isBusy { break }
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

    func runBaseSuiteAsync(item: ImprovementItem, phase: String) {
        guard let project = selectedProject else { return }
        isBusy = true
        busyMessage = "Đang chạy base-suite.sh (\(phase == "before" ? "Trước / main" : "Sau / worktree")) cho #\(item.id)..."
        bannerError = nil
        let engineRef = engine
        Task.detached(priority: .userInitiated) {
            do {
                let run = try engineRef.runBaseSuiteMeasurement(project: project, item: item, phase: phase) { logPath in
                    Task { @MainActor in self.startLiveLogPolling(path: logPath) }
                }
                await MainActor.run {
                    self.isBusy = false
                    self.busyMessage = ""
                    self.bannerSuccess = "Hoàn tất đo Bộ nền (\(phase)): \(run.score)/\(run.total)."
                    self.refreshAll()
                }
            } catch {
                await MainActor.run {
                    self.isBusy = false
                    self.busyMessage = ""
                    self.bannerError = error.localizedDescription
                    self.refreshAll()
                }
            }
        }
    }

    func runCanaryTestAsync(provider: WorkerProvider) {
        guard let project = selectedProject else { return }
        let model = provider == .claude ? defaultProposerModel : defaultCriticModel
        let effort = provider == .claude ? defaultProposerEffort.rawValue : nil
        isBusy = true
        busyMessage = "Đang chạy bài thử Canary & kiểm tra JSON trên \(provider.displayName) (\(model))..."
        bannerError = nil
        let pathsCopy = paths
        let repoPath = project.repoPath
        Task.detached(priority: .userInitiated) {
            let res = WorkerAdapter.runCanaryTest(paths: pathsCopy, provider: provider, model: model, effort: effort, cwd: repoPath)
            await MainActor.run {
                self.isBusy = false
                self.busyMessage = ""
                self.canaryResults[provider] = res
                if res.leakedSecret {
                    self.bannerError = res.summary
                } else {
                    self.bannerSuccess = res.summary
                }
            }
        }
    }
}
