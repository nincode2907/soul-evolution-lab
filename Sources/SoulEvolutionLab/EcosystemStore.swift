import Foundation
import SoulLabKit
import SwiftUI

/// The life of every project around the improvement lab: the portfolio («Nhà»), running services, releases and births.
/// Logic lives in SoulLabKit; this class runs it off the main thread and publishes the result.
@MainActor
final class EcosystemStore: ObservableObject {
    let db: LabDatabase
    let paths: LabPaths

    // Hooks into the main store (status bar, live log, project list, banners).
    var setBusy: (String?) -> Void = { _ in }
    var followLog: (String) -> Void = { _ in }
    var labChanged: () -> Void = {}
    var notify: (_ success: String?, _ error: String?) -> Void = { _, _ in }

    // Portfolio
    @Published var entries: [PortfolioEntry] = []
    @Published var registry: DevHubRegistry?
    @Published var runtime: [String: RuntimeStatus] = [:]
    @Published var suggestions: [TodaySuggestion] = []
    @Published var scanning = false
    @Published var lastScan: Date?
    @Published private(set) var archived: Set<String> = []

    // Operations
    @Published var opsRunning: String?
    @Published var health: [String: HealthProbe] = [:]
    @Published var logSignals: [String: [String]] = [:]

    // Release
    @Published var releaseStatus: [String: (status: StepStatus, message: String)] = [:]
    @Published var releaseRunning = false
    @Published var releaseHistory: [String: [ReleaseRecord]] = [:]

    // Birth
    @Published var birthSteps: [BirthStep] = []
    @Published var birthRunning = false
    @Published var birthSpec: BirthSpec?

    /// «Phòng ý tưởng»: drafts worked on before a project is created, and the plan checklist after.
    let ideas: IdeaRoomStore

    init(db: LabDatabase, paths: LabPaths) {
        self.db = db
        self.paths = paths
        self.ideas = IdeaRoomStore(db: db, paths: paths)
        if let raw = db.getSetting(key: "portfolio_archived"), let list = try? JSONDecoder().decode([String].self, from: Data(raw.utf8)) {
            archived = Set(list)
        }
        ideas.eco = self
    }

    // MARK: - Portfolio

    func refresh(labProjects: [Project], waitingByProject: [String: Int]) {
        guard !scanning else { return }
        scanning = true
        let archivedNow = archived
        Task.detached(priority: .userInitiated) {
            let registry = DevHubRegistry.load()
            let paths = Portfolio.findRepos(root: Portfolio.defaultRoot)
            let containers = Runtime.containersByFolder()
            await MainActor.run {
                self.registry = registry
                self.entries.removeAll { !paths.contains($0.path) }   // folders that are gone
            }
            // Each repo appears as soon as its git facts are read (a few at a time), in the order of the folder list:
            // the owner sees the first cards at once instead of waiting for all of them (owner 03/12/2026).
            await withTaskGroup(of: (PortfolioEntry, RuntimeStatus).self) { group in
                var next = 0
                func add() {
                    guard next < paths.count else { return }
                    let path = paths[next]
                    next += 1
                    group.addTask {
                        let e = Portfolio.entry(path: path, registry: registry, labProjects: labProjects, archived: archivedNow)
                        return (e, Runtime.status(repoPath: path, ports: e.devHub?.services.compactMap(\.localPort) ?? [], containers: containers))
                    }
                }
                for _ in 0..<4 { add() }
                for await (entry, status) in group {
                    add()
                    await MainActor.run {
                        self.runtime[entry.path] = status
                        if let i = self.entries.firstIndex(where: { $0.path == entry.path }) {
                            self.entries[i] = entry
                        } else {
                            let order = paths.firstIndex(of: entry.path) ?? Int.max
                            let at = self.entries.firstIndex { (paths.firstIndex(of: $0.path) ?? Int.max) > order } ?? self.entries.count
                            self.entries.insert(entry, at: at)
                        }
                    }
                }
            }
            await MainActor.run {
                self.suggestions = TodayAdvisor.suggestions(entries: self.entries, waitingByProject: waitingByProject, running: self.runtime.mapValues(\.isRunning))
                self.lastScan = Date()
                self.scanning = false
            }
        }
    }

    func entry(for project: Project) -> PortfolioEntry? {
        let path = (project.repoPath as NSString).standardizingPath
        return entries.first { ($0.path as NSString).standardizingPath == path }
    }

    func setArchived(_ path: String, _ on: Bool) {
        if on { archived.insert(path) } else { archived.remove(path) }
        if let data = try? JSONEncoder().encode(archived.sorted()) { try? db.setSetting(key: "portfolio_archived", value: String(decoding: data, as: UTF8.self)) }
        if let i = entries.firstIndex(where: { $0.path == path }) {
            entries[i].stage = LifecycleStage.derive(lastCommit: entries[i].lastCommit, commitCount: entries[i].commitCount, archived: on)
        }
    }

    /// «Theo dõi»: the repo becomes a lab project (health, profile, improvement lab).
    func track(_ entry: PortfolioEntry) -> Project? {
        let known = (try? db.listProjects()) ?? []
        var id = LabPaths.slugify(entry.devHub?.id ?? entry.folderName)
        if known.contains(where: { $0.id == id }) { id += "-\(known.count + 1)" }
        let project = Project(id: id, name: entry.name, repoPath: entry.path, defaultBranch: entry.branch.isEmpty ? "main" : entry.branch,
                              rulesFiles: SoulEvolutionParser.discoverRuleFiles(repoPath: entry.path), priority: known.count + 1)
        do {
            try db.upsertProject(project)
            labChanged()
            return project
        } catch {
            notify(nil, error.localizedDescription)
            return nil
        }
    }

    // MARK: - Operations

    func kind(of project: Project) -> ProjectKind { entry(for: project)?.kind ?? ProjectKind.detect(repoPath: project.repoPath) }

    func hub(of project: Project) -> DevHubProject? { entry(for: project)?.devHub ?? registry?.project(forRepo: project.repoPath) }

    func opsConfig(for project: Project) -> OpsConfig {
        OpsConfig.load(db: db, projectId: project.id) ?? OpsConfig.suggested(kind: kind(of: project), repoPath: project.repoPath, hub: hub(of: project))
    }

    func saveOps(_ config: OpsConfig, for project: Project) {
        config.save(db: db, projectId: project.id)
        objectWillChange.send()
    }

    func refreshRuntime(for project: Project) {
        let ports = hub(of: project)?.services.compactMap(\.localPort) ?? []
        let path = project.repoPath
        let url = opsConfig(for: project).healthURL
        Task.detached {
            let status = Runtime.status(repoPath: path, ports: ports, containers: Runtime.containersByFolder())
            let probe = url.isEmpty ? nil : Runtime.health(url: url, timeoutSeconds: 4)
            await MainActor.run {
                self.runtime[(self.entry(for: project)?.path) ?? path] = status
                self.health[project.id] = probe
            }
        }
    }

    /// Runs one operation command of the project. `label` is what the status bar says while it runs.
    func runOps(project: Project, label: String, command: String, detached: Bool = false, then: (@MainActor (CommandOutput) -> Void)? = nil) {
        guard opsRunning == nil, !releaseRunning, !command.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        opsRunning = label
        setBusy("\(project.name) · \(label): \(command)")
        let log = paths.logsDir.appendingPathComponent("ops-\(project.id)-\(Int(Date().timeIntervalSince1970)).log")
        followLog(log.path)
        let repo = project.repoPath
        Task.detached(priority: .userInitiated) {
            let out = detached ? ProjectOps.startDetached(command, repoPath: repo, logURL: log) : ProjectOps.run(command, repoPath: repo, logURL: log, timeoutSeconds: 600)
            if detached { try? await Task.sleep(nanoseconds: 3_000_000_000) }   // let the server bind its port before the status is read
            await MainActor.run {
                self.opsRunning = nil
                self.setBusy(nil)
                if out.exitCode == 0 {
                    self.notify("\(project.name): \(label) xong.", nil)
                } else {
                    self.notify(nil, "\(project.name): \(label) lỗi (exit \(out.exitCode)). \(String(out.stderr.suffix(200)))")
                }
                self.refreshRuntime(for: project)
                then?(out)
            }
        }
    }

    /// Reads the project's logs and keeps the lines that look like failures.
    func scanLogs(project: Project) {
        let config = opsConfig(for: project)
        guard !config.logs.isEmpty else { notify(nil, "Chưa có lệnh xem log cho \(project.name)."); return }
        runOps(project: project, label: "Quét log", command: config.logs) { out in
            let lines = LogSignals.errors(in: out.stdout + "\n" + out.stderr)
            self.logSignals[project.id] = lines
            if lines.isEmpty { self.notify("\(project.name): log không có dòng lỗi nào.", nil) }
        }
    }

    // MARK: - Release

    func releaseSteps(for project: Project) -> [ReleaseStep] {
        ReleaseRunner.loadSteps(db: db, projectId: project.id)
            ?? ReleaseRunner.suggested(kind: kind(of: project), project: project, ops: opsConfig(for: project), repoPath: project.repoPath)
    }

    func saveReleaseSteps(_ steps: [ReleaseStep], for project: Project) {
        ReleaseRunner.saveSteps(steps, db: db, projectId: project.id)
        objectWillChange.send()
    }

    func resetReleaseSteps(for project: Project) {
        try? db.setSetting(projectId: project.id, key: "release.steps", value: "")
        objectWillChange.send()
    }

    func loadHistory(for project: Project) {
        releaseHistory[project.id] = ReleaseRunner.history(db: db, projectId: project.id).reversed()
    }

    func release(project: Project, steps: [ReleaseStep]) {
        guard !releaseRunning, opsRunning == nil else { return }
        releaseRunning = true
        releaseStatus = [:]
        setBusy("\(project.name) · Phát hành: bắt đầu")
        let db = db, logsDir = paths.logsDir
        Task.detached(priority: .userInitiated) {
            let record = ReleaseRunner.run(project: project, steps: steps, db: db, logsDir: logsDir,
                onStep: { id, status, message in
                    Task { @MainActor in
                        self.releaseStatus[id] = (status, message)
                        if status == .running, let s = steps.first(where: { $0.id == id }) { self.setBusy("\(project.name) · Phát hành: \(s.title)") }
                    }
                },
                onLog: { path in Task { @MainActor in self.followLog(path) } })
            await MainActor.run {
                self.releaseRunning = false
                self.setBusy(nil)
                self.loadHistory(for: project)
                self.refreshRuntime(for: project)
                if record.ok {
                    self.notify("\(project.name): đã phát hành \(record.tag).", nil)
                } else {
                    self.notify(nil, "\(project.name): phát hành dừng ở “\(record.failedStep)”. \(record.note)"
                        + (record.previousTag.isEmpty ? "" : " Có thể quay lại \(record.previousTag)."))
                }
            }
        }
    }

    func rollback(project: Project, tag: String, steps: [ReleaseStep]) {
        guard !releaseRunning, opsRunning == nil else { return }
        releaseRunning = true
        setBusy("\(project.name) · Quay lại \(tag)")
        let db = db, logsDir = paths.logsDir
        Task.detached(priority: .userInitiated) {
            let record = ReleaseRunner.rollback(project: project, tag: tag, steps: steps, db: db, logsDir: logsDir,
                                                onLog: { path in Task { @MainActor in self.followLog(path) } })
            await MainActor.run {
                self.releaseRunning = false
                self.setBusy(nil)
                self.loadHistory(for: project)
                self.refreshRuntime(for: project)
                if record.ok { self.notify("\(project.name): đang chạy lại bản \(tag).", nil) }
                else { self.notify(nil, "\(project.name): quay lại \(tag) lỗi. \(record.note)") }
            }
        }
    }

    // MARK: - Birth

    func planBirth(_ spec: BirthSpec) {
        guard !birthRunning else { return }
        birthSpec = spec
        birthSteps = ProjectBirth.plan(spec: spec, registry: registry ?? DevHubRegistry.load())
    }

    /// Runs the steps that are not done yet (also «Chạy tiếp» after a failure).
    func runBirth(enabled: Set<BirthStepID>, onFinish: (([BirthStep]) -> Void)? = nil) {
        guard let spec = birthSpec, !birthRunning else { return }
        birthRunning = true
        var steps = birthSteps
        for i in steps.indices where steps[i].status != .done {
            steps[i].enabled = enabled.contains(steps[i].id)
            steps[i].status = .pending
            steps[i].message = ""
        }
        birthSteps = steps
        setBusy("Khởi tạo \(spec.name)")
        let db = db, paths = paths
        Task.detached(priority: .userInitiated) {
            let done = ProjectBirth.run(spec: spec, steps: steps, paths: paths, db: db,
                onUpdate: { now in
                    Task { @MainActor in
                        self.birthSteps = now
                        if let running = now.first(where: { $0.status == .running }) { self.setBusy("Khởi tạo \(spec.name) · \(running.title)") }
                    }
                },
                onLog: { path in Task { @MainActor in self.followLog(path) } })
            await MainActor.run {
                self.birthSteps = done
                self.birthRunning = false
                self.setBusy(nil)
                self.labChanged()
                onFinish?(done)
                if let failed = done.first(where: { $0.status == .failed }) {
                    self.notify(nil, "Khởi tạo \(spec.name) dừng ở “\(failed.title)”: \(failed.message)")
                } else {
                    self.notify("Đã khởi tạo \(spec.name).", nil)
                }
            }
        }
    }

    var birthFinished: Bool { !birthSteps.isEmpty && !birthRunning && birthSteps.allSatisfy { $0.status == .done || $0.status == .skipped } }

    func clearBirth() {
        guard !birthRunning else { return }
        birthSpec = nil
        birthSteps = []
    }
}
