import Foundation

/// How a project is started, stopped and checked on this Mac. The lab proposes the commands from what the repo holds;
/// the owner edits them, and every one is shown before it runs (owner 03/12/2026: the lab may restart services and push,
/// only on his button, only for the project it belongs to).
public struct OpsConfig: Codable, Equatable, Sendable {
    public var start: String
    public var stop: String
    public var restart: String
    public var logs: String
    public var healthURL: String
    /// The start command keeps running (a dev server): the lab starts it in the background and keeps its output in a log file.
    public var detached: Bool

    public init(start: String = "", stop: String = "", restart: String = "", logs: String = "", healthURL: String = "", detached: Bool = false) {
        self.start = start; self.stop = stop; self.restart = restart; self.logs = logs; self.healthURL = healthURL; self.detached = detached
    }

    public static func suggested(kind: ProjectKind, repoPath: String, hub: DevHubProject?) -> OpsConfig {
        let port = hub?.webPort
        let health = port.map { "http://127.0.0.1:\($0)/" } ?? ""
        switch kind {
        case .dockerWeb:
            return OpsConfig(start: "docker compose up -d", stop: "docker compose stop", restart: "docker compose restart",
                             logs: "docker compose logs --tail 200 --no-color", healthURL: health)
        case .nodeWeb:
            let script = packageScripts(repoPath: repoPath)
            let run = script.contains("dev") ? "npm run dev" : (script.contains("start") ? "npm start" : "")
            return OpsConfig(start: run, stop: port.map { "lsof -ti tcp:\($0) | xargs kill" } ?? "", healthURL: health, detached: true)
        case .python, .staticWeb:
            return OpsConfig(stop: port.map { "lsof -ti tcp:\($0) | xargs kill" } ?? "", healthURL: health, detached: true)
        case .chromeExtension, .swiftMac, .other:
            return OpsConfig()
        }
    }

    static func packageScripts(repoPath: String) -> Set<String> {
        guard let data = FileManager.default.contents(atPath: (repoPath as NSString).appendingPathComponent("package.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let scripts = json["scripts"] as? [String: Any] else { return [] }
        return Set(scripts.keys)
    }


    public static func load(db: LabDatabase, projectId: String) -> OpsConfig? {
        db.getSetting(projectId: projectId, key: "ops.config").flatMap { try? JSONDecoder().decode(OpsConfig.self, from: Data($0.utf8)) }
    }

    public func save(db: LabDatabase, projectId: String) {
        if let data = try? JSONEncoder().encode(self) { try? db.setSetting(projectId: projectId, key: "ops.config", value: String(decoding: data, as: UTF8.self)) }
    }
}

public struct ContainerInfo: Equatable, Sendable, Identifiable {
    public var name: String
    public var status: String
    public var ports: String
    public var id: String { name }
    public var isUp: Bool { status.lowercased().hasPrefix("up") }
}

public struct RuntimeStatus: Equatable, Sendable {
    public var listening: [Int] = []
    public var containers: [ContainerInfo] = []
    public var isRunning: Bool { !listening.isEmpty || containers.contains(where: \.isUp) }
}

public struct HealthProbe: Equatable, Sendable {
    public var ok: Bool
    public var detail: String
}

public enum Runtime {
    /// Every container on this Mac grouped by the folder its compose project was started from. One `docker ps` for all projects.
    public static func containersByFolder() -> [String: [ContainerInfo]] {
        let format = "{{.Names}}\t{{.Label \"com.docker.compose.project.working_dir\"}}\t{{.Status}}\t{{.Ports}}"
        guard let out = try? ProcessRunner.run(executable: "/bin/sh", arguments: ["-c", "docker ps -a --format '\(format)'"], timeoutSeconds: 10),
              out.exitCode == 0 else { return [:] }
        return parseContainers(out.stdout)
    }

    static func parseContainers(_ text: String) -> [String: [ContainerInfo]] {
        var map: [String: [ContainerInfo]] = [:]
        for line in text.split(separator: "\n") {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard cols.count >= 3, !cols[1].isEmpty else { continue }
            map[(cols[1] as NSString).standardizingPath, default: []].append(ContainerInfo(name: cols[0], status: cols[2], ports: cols.count > 3 ? cols[3] : ""))
        }
        return map
    }

    /// Containers started from the repo or a folder inside it, and which of the project's known ports answer.
    public static func status(repoPath: String, ports: [Int], containers: [String: [ContainerInfo]]) -> RuntimeStatus {
        let repo = (repoPath as NSString).standardizingPath
        let own = containers.filter { $0.key == repo || $0.key.hasPrefix(repo + "/") }.flatMap(\.value).sorted { $0.name < $1.name }
        return RuntimeStatus(listening: ports.filter(PortProbe.isListening), containers: own)
    }

    /// GET on the health URL: any answer below 500 means the service is up.
    public static func health(url: String, timeoutSeconds: Double = 8) -> HealthProbe {
        guard let u = URL(string: url), u.scheme?.hasPrefix("http") == true else { return HealthProbe(ok: false, detail: "URL kiểm sức khỏe không hợp lệ") }
        var req = URLRequest(url: u, timeoutInterval: timeoutSeconds)
        req.httpMethod = "GET"
        let done = DispatchSemaphore(value: 0)
        let box = ProbeBox()
        URLSession(configuration: .ephemeral).dataTask(with: req) { _, response, error in
            if let http = response as? HTTPURLResponse {
                box.set(HealthProbe(ok: http.statusCode < 500, detail: "HTTP \(http.statusCode)"))
            } else {
                box.set(HealthProbe(ok: false, detail: error?.localizedDescription ?? "không có trả lời"))
            }
            done.signal()
        }.resume()
        if done.wait(timeout: .now() + timeoutSeconds + 2) == .timedOut { return HealthProbe(ok: false, detail: "hết giờ \(Int(timeoutSeconds)) giây") }
        return box.get()
    }

    /// Waits until the health URL answers: a service needs a few seconds after `up -d`.
    public static func waitHealthy(url: String, attempts: Int = 10, pauseSeconds: Double = 3) -> HealthProbe {
        var last = HealthProbe(ok: false, detail: "chưa kiểm")
        for i in 0..<max(1, attempts) {
            last = health(url: url)
            if last.ok { return last }
            if i < attempts - 1 { Thread.sleep(forTimeInterval: pauseSeconds) }
        }
        return last
    }

    private final class ProbeBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value = HealthProbe(ok: false, detail: "không có trả lời")
        func set(_ v: HealthProbe) { lock.lock(); value = v; lock.unlock() }
        func get() -> HealthProbe { lock.lock(); defer { lock.unlock() }; return value }
    }
}

public enum ProjectOps {
    /// Runs one command of the project in its own folder, with the owner's git config (tags and pushes are his).
    public static func run(_ command: String, repoPath: String, logURL: URL? = nil, timeoutSeconds: Double = 900) -> CommandOutput {
        // The owner's git identity and ssh agent: a push to an ssh remote needs the agent the terminal uses.
        var env = GitInspector.ownerGitConfigEnv()
        if let sock = ProcessInfo.processInfo.environment["SSH_AUTH_SOCK"] { env["SSH_AUTH_SOCK"] = sock }
        return (try? ProcessRunner.run(executable: "/bin/sh", arguments: ["-c", command], cwd: repoPath, extraEnv: env,
                                timeoutSeconds: timeoutSeconds, liveLogURL: logURL))
            ?? CommandOutput(exitCode: 127, stdout: "", stderr: "Không chạy được lệnh.", durationMs: 0)
    }

    /// A dev server: started in the background, output to `logURL`; the lab does not wait for it to end.
    public static func startDetached(_ command: String, repoPath: String, logURL: URL) -> CommandOutput {
        let quoted = logURL.path.replacingOccurrences(of: "'", with: "'\\''")
        return run("nohup sh -c \(shellQuote(command)) > '\(quoted)' 2>&1 &", repoPath: repoPath, timeoutSeconds: 15)
    }

    public static func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Keys the example file lists that the real `.env` lacks. Only key names are read, never values.
    public static func missingEnvKeys(repoPath: String) -> [String] {
        func keys(_ rel: String) -> [String]? {
            guard let text = try? String(contentsOfFile: (repoPath as NSString).appendingPathComponent(rel), encoding: .utf8) else { return nil }
            return text.split(separator: "\n").compactMap { line in
                let t = line.trimmingCharacters(in: .whitespaces)
                guard !t.hasPrefix("#"), let eq = t.firstIndex(of: "=") else { return nil }
                let k = String(t[..<eq]).replacingOccurrences(of: "export ", with: "").trimmingCharacters(in: .whitespaces)
                return k.isEmpty ? nil : k
            }
        }
        guard let example = keys(".env.example"), let real = keys(".env") else { return [] }
        let have = Set(real)
        return example.filter { !have.contains($0) }
    }
}

/// Lines of a log that look like failures: the start of a ticket made from real use.
public enum LogSignals {
    static let patterns = ["error", "exception", "fatal", "panic", "traceback", "unhandled", "segfault", " 500 ", "econnrefused", "out of memory"]

    public static func errors(in text: String, limit: Int = 30) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let lower = line.lowercased()
            guard patterns.contains(where: lower.contains), !lower.contains("0 errors"), !lower.contains("no error") else { continue }
            // The same failure repeats with other timestamps and ids: compare without digits.
            let shape = String(lower.filter { !$0.isNumber }.prefix(120))
            if seen.insert(shape).inserted { out.append(String(line.prefix(300))) }
            if out.count >= limit { break }
        }
        return out
    }
}
