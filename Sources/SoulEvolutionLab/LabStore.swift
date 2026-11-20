import Foundation
import SoulLabKit
import SwiftUI

enum SidebarDestination: Hashable {
    case inbox
    case overview
    case items
    case evidence
    case budget
    case decisions
}

@MainActor
final class LabStore: ObservableObject {
    let paths: LabPaths
    let db: LabDatabase
    let engine: ImprovementEngine

    @Published var destination: SidebarDestination = .overview
    @Published var projects: [Project] = []
    @Published var selectedProjectId: String = "soulcore"
    @Published var allItems: [ImprovementItem] = []

    @Published var evolution: EvolutionStateSnapshot?
    @Published var decisions: [DecisionEntry] = []
    @Published var gitStatus: GitStatusSnapshot?
    @Published var dbBundle: SoulDBBundle?
    @Published var memoryReviews: [Int64: MemoryReview] = [:]
    @Published var jobs: [JobRecord] = []

    @Published var claudeProbe: CLIProbeResult?
    @Published var agyProbe: CLIProbeResult?
    @Published var claudeModels: [ModelOption] = []
    @Published var agyModels: [ModelOption] = []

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

        if let savedTok = database.getSetting(key: "daily_token_cap").flatMap(Int.init) {
            self.tokenCap = savedTok
        }
        if let savedCalls = database.getSetting(key: "daily_call_cap").flatMap(Int.init) {
            self.callCap = savedCalls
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
            let bundle = hasEvo ? SoulMySQLClient.loadBundle(paths: pathsCopy, tokenCap: tCap, callCap: cCap) : nil
            let cProbe = WorkerAdapter.probe(.claude)
            let aProbe = WorkerAdapter.probe(.agy)
            let cModels = WorkerAdapter.listModels(for: .claude)
            let aModels = WorkerAdapter.listModels(for: .agy)

            await MainActor.run {
                self.gitStatus = git
                self.evolution = evo
                self.decisions = decs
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
        criticProvider: WorkerProvider,
        criticModel: String,
        tokenCap: Int
    ) {
        guard let project = selectedProject else { return }
        isBusy = true
        busyMessage = "Đang chạy lập kế hoạch cho #\(item.id) (\(mode.label))..."
        bannerError = nil

        let engineRef = engine
        Task.detached(priority: .userInitiated) {
            do {
                let plan = try engineRef.runPlanning(
                    project: project,
                    item: item,
                    packet: packet,
                    packetContent: packetContent,
                    mode: mode,
                    proposerProvider: proposerProvider,
                    proposerModel: proposerModel,
                    criticProvider: criticProvider,
                    criticModel: criticModel,
                    tokenCap: tokenCap
                )
                await MainActor.run {
                    self.isBusy = false
                    self.busyMessage = ""
                    self.bannerSuccess = "Thẻ kế hoạch v\(plan.version) cho #\(item.id) đã sẵn sàng chờ duyệt."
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
            bannerSuccess = "Đã duyệt kế hoạch v\(plan.version) cho mục #\(item.id)."
            refreshAll()
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func executeItemAsync(item: ImprovementItem, plan: PlanRecord, provider: WorkerProvider, model: String) {
        guard let project = selectedProject else { return }
        isBusy = true
        busyMessage = "Đang chạy worker trong worktree cho mục #\(item.id)..."
        bannerError = nil

        let engineRef = engine
        Task.detached(priority: .userInitiated) {
            do {
                let card = try engineRef.executeAndMeasure(
                    project: project,
                    item: item,
                    plan: plan,
                    workerProvider: provider,
                    workerModel: model
                )
                await MainActor.run {
                    self.isBusy = false
                    self.busyMessage = ""
                    self.bannerSuccess = "Hoàn tất thực thi & đo kiểm #\(item.id) (verdict: \(card.verdict))."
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
            bannerSuccess = "Đã Merge mục #\(item.id) vào \(project.defaultBranch) (\(commit)). Nếu cần, hãy tự chạy `docker compose restart worker`."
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
}
