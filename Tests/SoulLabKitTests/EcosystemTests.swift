import Foundation
import Testing
@testable import SoulLabKit

@Suite("Ecosystem: Dev Hub registry, portfolio, operations, release and project birth")
struct EcosystemTests {
    static let registryText = """
    version: 1
    discovery_roots:
      - /tmp/personal
    projects:
      - name: JLPT Study
        id: jlpt-study
        path: /tmp/personal/MySeBrain/Tools/jlpt-study
        port_block: [17800, 17899]
        notes: FastAPI serves the UI. Preserve port 17815; 17816 is QA only.
        services:
          - name: app
            type: web
            local_port: 17815
            internal_port: 17815
            target_port: 17815
            hostname: jlpt-study.localhost
            container: null
            proxy_enabled: true
          - name: e2e
            type: auxiliary
            local_port: 17816
            proxy_enabled: false
            notes: Isolated browser-test database; never use for actual study.
      - name: Cross Neo
        id: cross-neo
        path: /tmp/projects/cross-neo
        port_block:
          - 15000
          - 15099
        services:
          - name: api
            type: api
            local_port: 15001
            container: cross-api-1
            proxy_enabled: false

    """

    @Test("Registry: inline and list port blocks, services with ports, hostnames and containers")
    func parseRegistry() {
        let projects = DevHubRegistry.parse(Self.registryText)
        #expect(projects.map(\.id) == ["jlpt-study", "cross-neo"])
        #expect(projects[0].portBlock == 17800...17899 && projects[1].portBlock == 15000...15099)
        #expect(projects[0].services.map(\.name) == ["app", "e2e"])
        #expect(projects[0].services[0].localPort == 17815 && projects[0].services[0].hostname == "jlpt-study.localhost")
        #expect(projects[0].services[0].container == nil && projects[0].services[0].proxyEnabled)
        #expect(projects[0].webPort == 17815)
        #expect(projects[1].services[0].container == "cross-api-1" && projects[1].webPort == 15001)
        #expect(projects[0].notes.hasPrefix("FastAPI"))
    }

    @Test("A repo finds its entry by its own path or by a registered tool inside it; the next block skips taken and busy ones")
    func lookupAndNextBlock() {
        let reg = DevHubRegistry(path: "/x", projects: DevHubRegistry.parse(Self.registryText))
        #expect(reg.project(forRepo: "/tmp/personal/MySeBrain")?.id == "jlpt-study")
        #expect(reg.project(forRepo: "/tmp/projects/cross-neo")?.id == "cross-neo")
        #expect(reg.project(forRepo: "/tmp/personal/other") == nil)
        #expect(reg.nextFreeBlock(isListening: { _ in false }) == 15100...15199, "15000 is taken")
        #expect(reg.nextFreeBlock(isListening: { $0 == 15150 }) == 15200...15299, "something listens inside 15100")
    }

    @Test("Reserving adds one entry in the registry's style; the same project or an overlapping block is refused")
    func reserve() throws {
        let box = Sandbox()
        try FileManager.default.createDirectory(at: box.root, withIntermediateDirectories: true)
        let file = box.root.appendingPathComponent("projects.yml").path
        try Self.registryText.write(toFile: file, atomically: true, encoding: .utf8)
        let reg = try #require(DevHubRegistry.load(path: file))
        let after = try reg.reserve(name: "Quán Cà Phê", id: "quan-ca-phe", path: "/tmp/personal/quan-ca-phe", block: 15100...15199,
                                    services: [DevHubService(name: "web", type: "web", localPort: 15100, hostname: "quan-ca-phe.localhost")])
        #expect(after.projects.count == 3)
        let again = try #require(DevHubRegistry.load(path: file))
        #expect(again.project(forRepo: "/tmp/personal/quan-ca-phe")?.webPort == 15100)
        #expect(again.projects[0] == reg.projects[0], "existing entries are untouched")
        #expect(throws: DevHubError.alreadyRegistered("quan-ca-phe")) {
            try again.reserve(name: "x", id: "quan-ca-phe", path: "/tmp/personal/quan-ca-phe", block: 15200...15299, services: [])
        }
        #expect(throws: DevHubError.blockTaken("Cross Neo")) {
            try again.reserve(name: "y", id: "y", path: "/tmp/personal/y", block: 15050...15149, services: [])
        }
    }

    @Test("Kinds are read from what the repo holds; a PWA manifest is not an extension")
    func kinds() throws {
        let box = Sandbox()
        func repo(_ name: String, _ files: [String: String]) throws -> String {
            let dir = box.root.appendingPathComponent(name)
            for (rel, text) in files {
                let url = dir.appendingPathComponent(rel)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try text.write(to: url, atomically: true, encoding: .utf8)
            }
            return dir.path
        }
        #expect(ProjectKind.detect(repoPath: try repo("a", ["docker-compose.yml": "services: {}", "package.json": "{}"])) == .dockerWeb)
        #expect(ProjectKind.detect(repoPath: try repo("b", ["manifest.json": "{\"manifest_version\": 3}", "package.json": "{}"])) == .chromeExtension)
        #expect(ProjectKind.detect(repoPath: try repo("c", ["public/manifest.json": "{\"name\": \"pwa\"}", "package.json": "{}"])) == .nodeWeb)
        #expect(ProjectKind.detect(repoPath: try repo("d", ["Package.swift": ""])) == .swiftMac)
        #expect(ProjectKind.detect(repoPath: try repo("e", ["index.html": ""])) == .staticWeb)
        #expect(ProjectKind.detect(repoPath: try repo("f", ["notes.txt": ""])) == .other)
    }

    @Test("Portfolio: repos at the root, repos one folder down, no worktrees, no ignored folders")
    func findRepos() throws {
        let box = Sandbox()
        let root = box.root.appendingPathComponent("personal")
        let fm = FileManager.default
        for dir in ["alpha/.git", "group/one/.git", "group/two/.git", "JARVIS/clone/.git", "plain", "loose"] {
            try fm.createDirectory(at: root.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        try "x".write(to: root.appendingPathComponent("loose/package.json"), atomically: true, encoding: .utf8)
        try fm.createDirectory(at: root.appendingPathComponent("wt"), withIntermediateDirectories: true)
        try "gitdir: /elsewhere".write(to: root.appendingPathComponent("wt/.git"), atomically: true, encoding: .utf8)
        let found = Portfolio.findRepos(root: root.path).map { String($0.dropFirst(root.path.count + 1)) }
        #expect(found == ["alpha", "group/one", "group/two", "loose"])
    }

    @Test("Stage from git activity: no commit is newborn, a month of silence is dormant, the owner's archive mark wins")
    func stages() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(LifecycleStage.derive(lastCommit: nil, commitCount: 0, archived: false, now: now) == .newborn)
        #expect(LifecycleStage.derive(lastCommit: now.addingTimeInterval(-3600), commitCount: 2, archived: false, now: now) == .newborn)
        #expect(LifecycleStage.derive(lastCommit: now.addingTimeInterval(-86_400 * 5), commitCount: 40, archived: false, now: now) == .building)
        #expect(LifecycleStage.derive(lastCommit: now.addingTimeInterval(-86_400 * 45), commitCount: 40, archived: false, now: now) == .dormant)
        #expect(LifecycleStage.derive(lastCommit: now, commitCount: 40, archived: true, now: now) == .archived)
    }

    @Test("Today: decisions first, then unsaved work, then housekeeping; archived projects are left alone")
    func today() {
        func entry(_ name: String, kind: ProjectKind = .nodeWeb, git: Bool = true, dirty: Int = 0, unpushed: Int = 0, remote: String = "git@x",
                   hub: Bool = true, lab: String? = nil, stage: LifecycleStage = .building) -> PortfolioEntry {
            PortfolioEntry(path: "/p/\(name)", name: name, kind: kind, hasGit: git, branch: "main", lastCommit: Date(timeIntervalSince1970: 0), commitCount: 9,
                           dirtyFiles: dirty, unpushed: unpushed, remote: remote,
                           devHub: hub ? DevHubProject(id: name, name: name, path: "/p/\(name)", portBlock: 15000...15099, notes: "", services: []) : nil,
                           labProjectId: lab, stage: stage)
        }
        let list = TodayAdvisor.suggestions(
            entries: [entry("a", lab: "a"), entry("b", dirty: 14, lab: "b"), entry("c", git: false, lab: "c"), entry("d", remote: "", hub: false, lab: "d"),
                      entry("e", lab: "e", stage: .dormant), entry("f"), entry("g", dirty: 99, stage: .archived), entry("h", unpushed: 7, lab: "h")],
            waitingByProject: ["a": 2], running: ["/p/e": true])
        #expect(list.map(\.id) == ["waiting:/p/a", "dirty:/p/b", "nogit:/p/c", "noport:/p/d", "noremote:/p/d", "idle:/p/e", "unpushed:/p/h", "untracked:/p/f"])
        #expect(list[0].level == .act && list[0].title.contains("2 ticket"))
    }

    @Test("Containers are grouped by the folder their compose project started from; a repo owns those in its subfolders")
    func containers() {
        let map = Runtime.parseContainers("web-1\t/p/app\tUp 3 hours\t127.0.0.1:15700->15700/tcp\napi-1\t/p/app/api\tExited (0) 2 days ago\t\nloose\t\tUp 1 hour\t\n")
        let status = Runtime.status(repoPath: "/p/app", ports: [], containers: map)
        #expect(status.containers.map(\.name) == ["api-1", "web-1"] && status.isRunning)
        #expect(Runtime.status(repoPath: "/p/ap", ports: [], containers: map).containers.isEmpty, "a name that only starts the same is another project")
    }

    @Test("Only key names of .env are compared; values are never read into the result")
    func envKeys() throws {
        let box = Sandbox()
        try FileManager.default.createDirectory(at: box.root, withIntermediateDirectories: true)
        try "# c\nA=1\nexport B=2\nC=\n".write(to: box.root.appendingPathComponent(".env.example"), atomically: true, encoding: .utf8)
        try "A=secret-value\n".write(to: box.root.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        let missing = ProjectOps.missingEnvKeys(repoPath: box.root.path)
        #expect(missing == ["B", "C"])
    }

    @Test("Log signals: failures once per shape, clean lines ignored")
    func logSignals() {
        let lines = LogSignals.errors(in: "10:01 GET /a 200\n10:02 ERROR db timeout id=17\n10:03 ERROR db timeout id=18\nBuild finished with 0 errors\nTraceback (most recent call last):\n")
        #expect(lines == ["10:02 ERROR db timeout id=17", "Traceback (most recent call last):"])
    }

    @Test("Release tags count up within a day; the preview is the exact lines of the enabled steps")
    func releaseTagsAndPreview() {
        let day = Date(timeIntervalSince1970: 1_796_256_000)
        let first = ReleaseRunner.nextTag(existing: [], now: day)
        #expect(first.hasPrefix("release-2026."))
        #expect(ReleaseRunner.nextTag(existing: [first], now: day) == first + "-2")
        #expect(ReleaseRunner.nextTag(existing: [first, first + "-2"], now: day) == first + "-3")
        let steps = [ReleaseStep(id: "build", title: "Build", command: "docker compose build"), ReleaseStep(id: "x", title: "Off", command: "rm -rf /", enabled: false),
                     ReleaseStep(id: "tag", title: "Tag", kind: .tag), ReleaseStep(id: "push", title: "Push", kind: .push)]
        #expect(ReleaseRunner.preview(steps: steps, tag: "release-1", branch: "main")
                == ["docker compose build", "git tag -a 'release-1' -m 'Phát hành release-1'", "git push origin 'main' && git push origin 'release-1'"])
        #expect(ReleaseRunner.rollbackCommands(tag: "release-0", branch: "main", steps: steps) == ["git checkout -q 'release-0'", "docker compose build", "git checkout -q 'main'"])
        // Names come from the repo: a hostile one stays one quoted word, and only the lab's own tags can be gone back to.
        #expect(ReleaseRunner.rollbackCommands(tag: "x; rm -rf ~", branch: "a$(id)", steps: [])
                == ["git checkout -q 'x; rm -rf ~'", "git checkout -q 'a$(id)'"])
        #expect(ReleaseRunner.isReleaseTag("release-2026.12.03") && ReleaseRunner.isReleaseTag("release-2026.12.03-2"))
        #expect(!ReleaseRunner.isReleaseTag("release-1; rm -rf ~") && !ReleaseRunner.isReleaseTag("v1.0") && !ReleaseRunner.isReleaseTag("release-2026.12.03\nx"))
    }

    @Test("A release runs its steps in order, tags only after they pass, refuses a dirty tree, and stops at the failing step without a tag")
    func releaseRun() throws {
        let box = Sandbox()
        let repo = box.makeRepo(files: ["a.txt": "1"])
        let db = try LabDatabase(path: ":memory:")
        let project = Project(id: "p", name: "P", repoPath: repo)
        try db.upsertProject(project)
        try FileManager.default.createDirectory(at: box.paths.logsDir, withIntermediateDirectories: true)
        var seen: [String] = []
        let good = [ReleaseStep(id: "check", title: "Kiểm", command: "test -f a.txt && echo $LAB_RELEASE_TAG"), ReleaseStep(id: "tag", title: "Tag", kind: .tag)]
        let ok = ReleaseRunner.run(project: project, steps: good, db: db, logsDir: box.paths.logsDir, onStep: { id, s, _ in seen.append("\(id):\(s.rawValue)") }, onLog: { _ in })
        #expect(ok.ok && ReleaseRunner.tags(repoPath: repo) == [ok.tag])
        #expect(seen == ["check:running", "check:done", "tag:running", "tag:done"])

        let bad = [ReleaseStep(id: "check", title: "Kiểm", command: "exit 3"), ReleaseStep(id: "tag", title: "Tag", kind: .tag)]
        let failed = ReleaseRunner.run(project: project, steps: bad, db: db, logsDir: box.paths.logsDir, onStep: { _, _, _ in }, onLog: { _ in })
        #expect(!failed.ok && failed.failedStep == "Kiểm" && failed.previousTag == ok.tag)
        #expect(ReleaseRunner.tags(repoPath: repo) == [ok.tag], "no tag on a failed release")
        #expect(ReleaseRunner.history(db: db, projectId: "p").map(\.ok) == [true, false])

        try "2".write(toFile: repo + "/a.txt", atomically: true, encoding: .utf8)
        let dirty = ReleaseRunner.run(project: project, steps: good, db: db, logsDir: box.paths.logsDir, onStep: { _, _, _ in }, onLog: { _ in })
        #expect(!dirty.ok && dirty.note.contains("chưa commit"))
        #expect(ReleaseRunner.history(db: db, projectId: "p").count == 2, "a refused release ran nothing and is not history")
    }

    @Test("Birth plan follows the kind: a Docker web app gets ports and Docker, an extension gets a manifest, neither gets the other's")
    func birthPlan() {
        let reg = DevHubRegistry(path: "/x", projects: [])
        let web = ProjectBirth.plan(spec: BirthSpec(name: "Quán Cà Phê", idea: "x", kind: .dockerWeb), registry: reg).map(\.id)
        #expect(web == [.folder, .git, .files, .ports, .docker, .register, .ai, .commit, .github])
        let ext = ProjectBirth.plan(spec: BirthSpec(name: "Ext", idea: "x", kind: .chromeExtension, createGitHub: false), registry: reg)
        #expect(ext.map(\.id) == [.folder, .git, .files, .manifest, .register, .ai, .commit, .github])
        #expect(ext.last?.enabled == false)
    }

    @Test("Birth of a Docker web app: folder, git, files, a reserved block, compose on loopback, lab project, first commit; running again changes nothing")
    func birthRun() throws {
        let box = Sandbox()
        let root = box.root.appendingPathComponent("personal").path
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        let registry = box.root.appendingPathComponent("projects.yml").path
        try Self.registryText.write(toFile: registry, atomically: true, encoding: .utf8)
        let db = try LabDatabase(path: ":memory:")
        let spec = BirthSpec(name: "Quán Cà Phê", idea: "Sổ bán hàng cho quán.", kind: .dockerWeb, root: root, createGitHub: false, aiBootstrap: false)
        let plan = ProjectBirth.plan(spec: spec, registry: DevHubRegistry.load(path: registry))
        var updates = 0
        let done = ProjectBirth.run(spec: spec, steps: plan, paths: box.paths, db: db, registryPath: registry, onUpdate: { _ in updates += 1 })

        #expect(done.map(\.status) == [.done, .done, .done, .done, .done, .done, .skipped, .done, .skipped], "\(done.map { "\($0.id.rawValue): \($0.message)" })")
        #expect(updates >= 14, "every step reports running and done")
        let repo = spec.repoPath
        #expect(repo.hasSuffix("/personal/quan-ca-phe"))
        let hub = try #require(DevHubRegistry.load(path: registry)?.project(forRepo: repo))
        #expect(hub.portBlock != nil && hub.webPort == hub.portBlock?.lowerBound && hub.services.first?.hostname == "quan-ca-phe.localhost")
        let compose = try String(contentsOfFile: repo + "/compose.yaml", encoding: .utf8)
        #expect(compose.contains("\"127.0.0.1:${APP_PORT:-\(hub.webPort!)}"))
        #expect(try String(contentsOfFile: repo + "/.env.example", encoding: .utf8).contains("APP_PORT=\(hub.webPort!)"))
        #expect(try String(contentsOfFile: repo + "/docs/idea.md", encoding: .utf8).contains("Sổ bán hàng cho quán."))
        #expect(try db.listProjects().contains { $0.id == "quan-ca-phe" && $0.repoPath == repo })
        #expect(box.git(repo, ["log", "--format=%s"]).contains("Khởi tạo Quán Cà Phê"))
        #expect(box.git(repo, ["status", "--porcelain"]).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        try "sếp sửa".write(toFile: repo + "/README.md", atomically: true, encoding: .utf8)
        let again = ProjectBirth.run(spec: spec, steps: plan, paths: box.paths, db: db, registryPath: registry, onUpdate: { _ in })
        #expect(again.first { $0.id == .ports }?.message.contains("đã có khối") == true)
        #expect(try String(contentsOfFile: repo + "/README.md", encoding: .utf8) == "sếp sửa", "existing files are never overwritten")
        #expect(DevHubRegistry.load(path: registry)?.projects.count == 3, "one block, not two")
    }

    @Test("The setup brief carries the owner's skill word for word, his idea, and the block Dev Hub already gave")
    func aiBrief() throws {
        let box = Sandbox()
        try FileManager.default.createDirectory(at: box.root, withIntermediateDirectories: true)
        let skill = box.root.appendingPathComponent("SKILL.md").path
        try "# Project AI Bootstrap\nGiữ AGENTS.md gọn.".write(toFile: skill, atomically: true, encoding: .utf8)
        let spec = BirthSpec(name: "Quán", idea: "Sổ bán hàng", kind: .dockerWeb, root: "/tmp/p", skillPath: skill)
        let hub = DevHubProject(id: "quan", name: "Quán", path: "/tmp/p/quan", portBlock: 15100...15199, notes: "", services: [DevHubService(name: "web", localPort: 15100)])
        let brief = ProjectBirth.aiBrief(spec: spec, hub: hub)
        #expect(brief.contains("Giữ AGENTS.md gọn.") && brief.contains("Sổ bán hàng"))
        #expect(brief.contains("15100–15199") && brief.contains("KHÔNG xin khối khác"))
        #expect(brief.contains("không chạy git commit/push"))
    }
}

@Suite("Ecosystem on the real workspace (only with SOUL_LAB_SCAN=1)")
struct EcosystemLiveTests {
    @Test("Prints what the “Nhà” screen would show", .enabled(if: ProcessInfo.processInfo.environment["SOUL_LAB_SCAN"] == "1"))
    func scanWorkspace() {
        let registry = DevHubRegistry.load()
        print("REGISTRY projects:", registry?.projects.count ?? -1, "next block:", registry?.nextFreeBlock().map { "\($0)" } ?? "nil")
        let entries = Portfolio.scan(registry: registry, labProjects: [])
        let containers = Runtime.containersByFolder()
        for e in entries {
            let rt = Runtime.status(repoPath: e.path, ports: e.devHub?.services.compactMap(\.localPort) ?? [], containers: containers)
            print("ROW", e.folderName, "|", e.kind.rawValue, "|", e.stage.rawValue, "|", e.branch, "| dirty", e.dirtyFiles, "| unpushed", e.unpushed,
                  "| hub", e.devHub?.id ?? "-", "| up", rt.listening, "| containers", rt.containers.filter(\.isUp).count, "/", rt.containers.count)
        }
        for s in TodayAdvisor.suggestions(entries: entries, waitingByProject: [:], running: [:]).prefix(12) { print("TODAY", s.level, s.title) }
    }
}

@Suite("Birth: names")
struct BirthNameTests {
    @Test("A name without letters or digits gives no folder; Vietnamese names become plain slugs")
    func slugs() {
        #expect(BirthSpec(name: "  ", idea: "", kind: .other).slug.isEmpty)
        #expect(BirthSpec(name: "—", idea: "", kind: .other).slug.isEmpty)
        #expect(BirthSpec(name: "Sổ Quán Cà Phê", idea: "", kind: .other, root: "/r").repoPath == "/r/so-quan-ca-phe")
    }
}
