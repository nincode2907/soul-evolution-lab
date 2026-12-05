import Foundation

/// One step of a release. Shell steps run in the repo; the others are done by the lab itself.
public struct ReleaseStep: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case shell, health, tag, push }
    public var id: String
    public var title: String
    public var kind: Kind
    public var command: String
    public var enabled: Bool

    public init(id: String, title: String, kind: Kind = .shell, command: String = "", enabled: Bool = true) {
        self.id = id; self.title = title; self.kind = kind; self.command = command; self.enabled = enabled
    }
}

public enum StepStatus: String, Codable, Sendable { case pending, running, done, failed, skipped }

public struct ReleaseRecord: Codable, Equatable, Sendable, Identifiable {
    public var tag: String
    public var at: String
    public var ok: Bool
    public var commit: String
    public var previousTag: String
    public var failedStep: String
    public var note: String
    public var id: String { tag + at }
}

/// Release = check → build → start → health → tag → push, in that order: a tag is only put on code that came up healthy,
/// and the previous tag stays the point to go back to.
public enum ReleaseRunner {
    public static func suggested(kind: ProjectKind, project: Project, ops: OpsConfig, repoPath: String) -> [ReleaseStep] {
        var steps: [ReleaseStep] = project.verifyCommands.sorted { $0.key < $1.key }.map {
            ReleaseStep(id: "verify-\($0.key)", title: "Kiểm: \($0.key)", command: $0.value)
        }
        let scripts = OpsConfig.packageScripts(repoPath: repoPath)
        switch kind {
        case .dockerWeb:
            steps.append(ReleaseStep(id: "build", title: "Build image", command: "docker compose build"))
            steps.append(ReleaseStep(id: "start", title: "Khởi động bản mới", command: ops.start.isEmpty ? "docker compose up -d" : ops.start))
        case .chromeExtension:
            if scripts.contains("build") { steps.append(ReleaseStep(id: "build", title: "Build", command: "npm run build")) }
            steps.append(ReleaseStep(id: "zip", title: "Đóng gói .zip để đưa lên Store",
                                     command: "mkdir -p release && zip -qr \"release/\(project.id)-$LAB_RELEASE_TAG.zip\" . -x '.git/*' 'node_modules/*' 'release/*' '*.zip'"))
        case .swiftMac:
            if FileManager.default.fileExists(atPath: (repoPath as NSString).appendingPathComponent("scripts/build-app.sh")) {
                steps.append(ReleaseStep(id: "build", title: "Build app", command: "sh scripts/build-app.sh"))
            } else {
                steps.append(ReleaseStep(id: "build", title: "Build", command: "swift build -c release"))
            }
        case .nodeWeb:
            if scripts.contains("build") { steps.append(ReleaseStep(id: "build", title: "Build", command: "npm run build")) }
        case .python, .staticWeb, .other:
            break
        }
        if !ops.healthURL.isEmpty, kind.hasServer {
            steps.append(ReleaseStep(id: "health", title: "Kiểm sức khỏe \(ops.healthURL)", kind: .health, command: ops.healthURL,
                                     enabled: kind == .dockerWeb))
        }
        steps.append(ReleaseStep(id: "tag", title: "Gắn tag phiên bản", kind: .tag))
        steps.append(ReleaseStep(id: "push", title: "Push nhánh và tag lên origin", kind: .push, enabled: false))
        return steps
    }

    public static func loadSteps(db: LabDatabase, projectId: String) -> [ReleaseStep]? {
        db.getSetting(projectId: projectId, key: "release.steps").flatMap { try? JSONDecoder().decode([ReleaseStep].self, from: Data($0.utf8)) }
    }

    public static func saveSteps(_ steps: [ReleaseStep], db: LabDatabase, projectId: String) {
        if let data = try? JSONEncoder().encode(steps) { try? db.setSetting(projectId: projectId, key: "release.steps", value: String(decoding: data, as: UTF8.self)) }
    }

    public static func history(db: LabDatabase, projectId: String) -> [ReleaseRecord] {
        db.getSetting(projectId: projectId, key: "release.history").flatMap { try? JSONDecoder().decode([ReleaseRecord].self, from: Data($0.utf8)) } ?? []
    }

    static func append(_ record: ReleaseRecord, db: LabDatabase, projectId: String) {
        let all = Array((history(db: db, projectId: projectId) + [record]).suffix(50))
        if let data = try? JSONEncoder().encode(all) { try? db.setSetting(projectId: projectId, key: "release.history", value: String(decoding: data, as: UTF8.self)) }
    }

    static func git(_ args: String, _ repo: String) -> String {
        ProjectOps.run("git \(args)", repoPath: repo, timeoutSeconds: 60).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `release-2026.12.03` then `-2`, `-3` for more releases on the same day.
    public static func nextTag(existing: [String], now: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy.MM.dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        let base = "release-" + f.string(from: now)
        if !existing.contains(base) { return base }
        var n = 2
        while existing.contains("\(base)-\(n)") { n += 1 }
        return "\(base)-\(n)"
    }

    public static func tags(repoPath: String) -> [String] {
        git("tag --list 'release-*' --sort=-creatordate", repoPath).split(separator: "\n").map(String.init)
    }

    /// Reasons not to release now. A release describes a commit: uncommitted work would be built but not tagged.
    public static func blockers(repoPath: String) -> [String] {
        var out: [String] = []
        let dirty = git("status --porcelain", repoPath).split(separator: "\n").count
        if dirty > 0 { out.append("Còn \(dirty) file chưa commit: commit (hoặc cất đi) rồi mới phát hành.") }
        if git("rev-parse --verify -q HEAD", repoPath).isEmpty { out.append("Repo chưa có commit nào.") }
        return out
    }

    /// The exact lines the release will run, in order: what the owner reads before pressing the button.
    public static func preview(steps: [ReleaseStep], tag: String, branch: String) -> [String] {
        steps.filter(\.enabled).map { s in
            switch s.kind {
            case .shell: return s.command
            case .health: return "GET \(s.command)  (chờ tới 30 giây; ≥ 500 hoặc không trả lời là hỏng)"
            case .tag: return "git tag -a \(ProjectOps.shellQuote(tag)) -m \(ProjectOps.shellQuote("Phát hành \(tag)"))"
            case .push: return "git push origin \(ProjectOps.shellQuote(branch)) && git push origin \(ProjectOps.shellQuote(tag))"
            }
        }
    }

    public static func run(project: Project, steps: [ReleaseStep], db: LabDatabase, logsDir: URL, now: Date = Date(),
                           onStep: (String, StepStatus, String) -> Void, onLog: (String) -> Void) -> ReleaseRecord {
        let repo = project.repoPath
        let existing = tags(repoPath: repo)
        let tag = nextTag(existing: existing, now: now)
        let branch = git("branch --show-current", repo)
        var record = ReleaseRecord(tag: tag, at: ISO8601DateFormatter().string(from: now), ok: false, commit: git("rev-parse --short HEAD", repo),
                                   previousTag: existing.first ?? "", failedStep: "", note: "")
        let stamp = Int(now.timeIntervalSince1970)

        func shell(_ id: String, _ command: String) -> CommandOutput {
            let log = logsDir.appendingPathComponent("release-\(project.id)-\(stamp)-\(id).log")
            onLog(log.path)
            return ProjectOps.run("export LAB_RELEASE_TAG=\(ProjectOps.shellQuote(tag)); \(command)", repoPath: repo, logURL: log, timeoutSeconds: 1800)
        }

        let blocked = blockers(repoPath: repo)
        if !blocked.isEmpty {
            record.failedStep = "Kiểm trước khi phát hành"
            record.note = blocked.joined(separator: " ")
            return record   // nothing ran: not part of the history
        }

        for step in steps where step.enabled {
            onStep(step.id, .running, "")
            var ok = true
            var message = ""
            switch step.kind {
            case .shell:
                let out = shell(step.id, step.command)
                ok = out.exitCode == 0
                message = ok ? "\(out.durationMs / 1000) giây" : "exit \(out.exitCode): \(String((out.stderr.isEmpty ? out.stdout : out.stderr).suffix(300)))"
            case .health:
                let probe = Runtime.waitHealthy(url: step.command)
                ok = probe.ok
                message = probe.detail
            case .tag:
                let out = shell(step.id, "git tag -a \(ProjectOps.shellQuote(tag)) -m \(ProjectOps.shellQuote("Phát hành \(tag)"))")
                ok = out.exitCode == 0
                message = ok ? tag : String(out.stderr.suffix(300))
            case .push:
                let out = shell(step.id, "git push origin \(ProjectOps.shellQuote(branch)) && git push origin \(ProjectOps.shellQuote(tag))")
                ok = out.exitCode == 0
                message = ok ? "đã push \(branch) và \(tag)" : String(out.stderr.suffix(300))
            }
            onStep(step.id, ok ? .done : .failed, message)
            if !ok {
                record.failedStep = step.title
                record.note = message
                append(record, db: db, projectId: project.id)
                return record
            }
        }
        record.ok = true
        append(record, db: db, projectId: project.id)
        return record
    }

    /// Only tags the lab itself made (`release-2026.12.03`, `release-2026.12.03-2`) can be gone back to: tag and branch names come
    /// from the repo and end up in shell commands, so they are checked here and quoted wherever they are used.
    public static func isReleaseTag(_ tag: String) -> Bool {
        tag.range(of: #"^release-[0-9]{4}\.[0-9]{2}\.[0-9]{2}(-[0-9]+)?$"#, options: .regularExpression) != nil
    }

    /// Going back: build and start the code of `tag`, then return the checkout to the branch. The branch itself is not moved.
    public static func rollbackCommands(tag: String, branch: String, steps: [ReleaseStep]) -> [String] {
        let rebuild = steps.filter { $0.enabled && $0.kind == .shell && ["build", "start"].contains($0.id) }.map(\.command)
        return ["git checkout -q \(ProjectOps.shellQuote(tag))"] + rebuild + ["git checkout -q \(ProjectOps.shellQuote(branch))"]
    }

    public static func rollback(project: Project, tag: String, steps: [ReleaseStep], db: LabDatabase, logsDir: URL, now: Date = Date(),
                                onLog: (String) -> Void) -> ReleaseRecord {
        let repo = project.repoPath
        let branch = git("branch --show-current", repo)
        var record = ReleaseRecord(tag: "quay-lại-\(tag)", at: ISO8601DateFormatter().string(from: now), ok: false, commit: "",
                                   previousTag: tag, failedStep: "", note: "")
        guard isReleaseTag(tag) else {
            record.failedStep = "Kiểm trước khi quay lại"
            record.note = "“\(tag)” không phải tag phát hành do lab đặt."
            return record
        }
        let blocked = blockers(repoPath: repo)
        guard blocked.isEmpty, !branch.isEmpty else {
            record.failedStep = "Kiểm trước khi quay lại"
            record.note = blocked.isEmpty ? "Repo không ở trên nhánh nào." : blocked.joined(separator: " ")
            return record
        }
        let commands = rollbackCommands(tag: tag, branch: branch, steps: steps)
        let log = logsDir.appendingPathComponent("release-\(project.id)-\(Int(now.timeIntervalSince1970))-rollback.log")
        onLog(log.path)
        // The last command (back to the branch) runs whatever happens to the ones before it.
        let body = commands.dropLast().joined(separator: " && ")
        let out = ProjectOps.run("(\(body)); status=$?; \(commands.last!); exit $status", repoPath: repo, logURL: log, timeoutSeconds: 1800)
        record.ok = out.exitCode == 0
        record.commit = git("rev-parse --short \(ProjectOps.shellQuote(tag))", repo)
        if !record.ok { record.failedStep = "Quay lại \(tag)"; record.note = String(out.stderr.suffix(300)) }
        append(record, db: db, projectId: project.id)
        return record
    }
}
