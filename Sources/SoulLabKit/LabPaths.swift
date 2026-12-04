import CryptoKit
import Foundation

public struct LabPaths: Sendable {
    public let rootDir: URL

    public init(rootDir: URL? = nil) {
        if let rootDir {
            self.rootDir = rootDir
        } else if let override = ProcessInfo.processInfo.environment["SOUL_LAB_ROOT"], !override.isEmpty {
            // For trying the app on a throwaway data folder without touching ~/.soul-lab.
            self.rootDir = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            self.rootDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".soul-lab", isDirectory: true)
        }
    }

    public var databaseURL: URL { rootDir.appendingPathComponent("lab.sqlite") }
    public var configURL: URL { rootDir.appendingPathComponent("config.json") }
    public var secretsDir: URL { rootDir.appendingPathComponent("secrets", isDirectory: true) }
    public var mysqlConfigURL: URL { secretsDir.appendingPathComponent("mysql-ro.cnf") }
    public var packetsDir: URL { rootDir.appendingPathComponent("packets", isDirectory: true) }
    public var logsDir: URL { rootDir.appendingPathComponent("logs", isDirectory: true) }
    public var artifactsDir: URL { rootDir.appendingPathComponent("artifacts", isDirectory: true) }
    public var worktreesDir: URL { rootDir.appendingPathComponent("worktrees", isDirectory: true) }
    public var privateExamsDir: URL { rootDir.appendingPathComponent("private/exams", isDirectory: true) }
    public var stopFileURL: URL { rootDir.appendingPathComponent("STOP") }
    /// The lab's copy of codex-server `data/models.json` (model prices).
    public var modelsCatalogURL: URL { rootDir.appendingPathComponent("models.json") }
    /// Copies of every `result.json` the lab measured, kept after the worktree is gone (tab «So sánh»).
    public var resultsArchiveDir: URL { artifactsDir.appendingPathComponent("results", isDirectory: true) }

    public func worktreePath(projectId: String, itemId: Int64) -> URL {
        worktreesDir
            .appendingPathComponent(projectId, isDirectory: true)
            .appendingPathComponent("item-\(itemId)", isDirectory: true)
    }

    public func ensureDirectories() throws {
        let fm = FileManager.default
        let dirs = [rootDir, secretsDir, packetsDir, logsDir, artifactsDir, worktreesDir, privateExamsDir]
        for dir in dirs {
            if !fm.fileExists(atPath: dir.path) {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
        }
    }

    public var isStopped: Bool {
        FileManager.default.fileExists(atPath: stopFileURL.path)
    }

    public func setStopFlag(_ active: Bool) throws {
        try ensureDirectories()
        if active {
            let stamp = ISO8601DateFormatter().string(from: Date())
            try "STOP requested at \(stamp)\n".write(to: stopFileURL, atomically: true, encoding: .utf8)
        } else if FileManager.default.fileExists(atPath: stopFileURL.path) {
            try FileManager.default.removeItem(at: stopFileURL)
        }
    }

    public static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256Hex(_ string: String) -> String {
        sha256Hex(Data(string.utf8))
    }

    public static func slugify(_ input: String) -> String {
        let folded = input.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .replacingOccurrences(of: "đ", with: "d")
            .replacingOccurrences(of: "Đ", with: "d")
        var out = ""
        var lastWasDash = false
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                out.append(Character(scalar))
                lastWasDash = false
            } else if !lastWasDash && !out.isEmpty {
                out.append("-")
                lastWasDash = true
            }
        }
        let trimmed = out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return trimmed.isEmpty ? "item" : String(trimmed.prefix(32))
    }
}

public struct CommandOutput: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let durationMs: Int
}

public enum ProcessRunner {
    private static let lock = NSLock()
    private static var runningProcesses: [ObjectIdentifier: Process] = [:]

    /// Runs a subprocess with a sanitized environment and optional real-time log file streaming.
    public static func run(
        executable: String,
        arguments: [String],
        cwd: String? = nil,
        stdinText: String? = nil,
        extraEnv: [String: String] = [:],
        timeoutSeconds: Double = 60,
        liveLogURL: URL? = nil,
        killGraceSeconds: Double = ProcessRunner.killGraceSeconds
    ) throws -> CommandOutput {
        if PreviewGuard.isPreview, PreviewGuard.blocks(executable: executable, arguments: arguments) {
            return CommandOutput(exitCode: 126, stdout: "", stderr: "Bản xem thử của My Lab không chạy lệnh ghi vào repo thật.", durationMs: 0)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let cwd {
            process.currentDirectoryURL = URL(fileURLWithPath: cwd, isDirectory: true)
        }

        // Strict environment filtering: keep PATH, HOME, LANG, USER, TMPDIR; NEVER pass ANTHROPIC_API_KEY / OPENAI_API_KEY / .env secrets.
        let currentEnv = ProcessInfo.processInfo.environment
        var env: [String: String] = [
            "PATH": "/Users/buivannin/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": currentEnv["HOME"] ?? FileManager.default.homeDirectoryForCurrentUser.path,
            "LANG": currentEnv["LANG"] ?? "en_US.UTF-8",
            "GIT_CONFIG_GLOBAL": "/dev/null",
        ]
        if let user = currentEnv["USER"] { env["USER"] = user }
        if let tmp = currentEnv["TMPDIR"] { env["TMPDIR"] = tmp }
        for (k, v) in extraEnv { env[k] = v }
        process.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        var logHandle: FileHandle?
        if let liveLogURL {
            FileManager.default.createFile(atPath: liveLogURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
            logHandle = try? FileHandle(forWritingTo: liveLogURL)
        }
        let logLock = NSLock()
        func appendLog(_ chunk: Data) {
            guard let logHandle, !chunk.isEmpty else { return }
            logLock.lock()
            logHandle.write(chunk)
            logLock.unlock()
        }

        if let stdinText {
            let inPipe = Pipe()
            process.standardInput = inPipe
            try process.run()
            let key = ObjectIdentifier(process)
            lock.lock(); runningProcesses[key] = process; lock.unlock()
            if let data = stdinText.data(using: .utf8) {
                inPipe.fileHandleForWriting.write(data)
            }
            try? inPipe.fileHandleForWriting.close()
        } else {
            try process.run()
            let key = ObjectIdentifier(process)
            lock.lock(); runningProcesses[key] = process; lock.unlock()
        }

        let start = Date()
        let key = ObjectIdentifier(process)
        defer {
            lock.lock(); runningProcesses.removeValue(forKey: key); lock.unlock()
            try? logHandle?.close()
        }

        // Read pipes concurrently in chunks so liveLogURL streams in real time
        var outData = Data()
        var errData = Data()
        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let fh = outPipe.fileHandleForReading
            while true {
                let chunk = fh.availableData
                if chunk.isEmpty { break }
                outData.append(chunk)
                appendLog(chunk)
            }
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let fh = errPipe.fileHandleForReading
            while true {
                let chunk = fh.availableData
                if chunk.isEmpty { break }
                errData.append(chunk)
                appendLog(chunk)
            }
            group.leave()
        }

        // Past the deadline: SIGTERM, then SIGKILL if the CLI ignores it (a codex critique on 02/12/2026 ignored SIGTERM and
        // `waitUntilExit` held the lab in «Đang lập kế hoạch» with no end). The log says why the run stopped.
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        var terminatedAt: Date?
        while process.isRunning {
            let now = Date()
            if terminatedAt == nil, now >= deadline {
                appendLog(Data("\n[My Lab] Hết giờ \(Int(timeoutSeconds)) giây: dừng tiến trình.\n".utf8))
                process.terminate()
                terminatedAt = now
            } else if let t = terminatedAt, now.timeIntervalSince(t) >= killGraceSeconds {
                appendLog(Data("[My Lab] Tiến trình không chịu dừng sau \(Int(killGraceSeconds)) giây: buộc dừng (SIGKILL).\n".utf8))
                kill(process.processIdentifier, SIGKILL)
                break
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        process.waitUntilExit()
        _ = group.wait(timeout: .now() + 5)

        let durationMs = Int(Date().timeIntervalSince(start) * 1000)
        return CommandOutput(
            exitCode: process.terminationStatus,
            stdout: String(data: outData, encoding: .utf8) ?? "",
            stderr: String(data: errData, encoding: .utf8) ?? "",
            durationMs: durationMs
        )
    }

    /// Time a process gets between SIGTERM and SIGKILL.
    public static let killGraceSeconds: Double = 10

    public static func terminateAllRunning() {
        lock.lock()
        let procs = Array(runningProcesses.values)
        lock.unlock()
        for p in procs where p.isRunning {
            p.terminate()
        }
        // The owner pressed Stop: a CLI that ignores SIGTERM must not keep the run going.
        DispatchQueue.global().asyncAfter(deadline: .now() + killGraceSeconds) {
            for p in procs where p.isRunning { kill(p.processIdentifier, SIGKILL) }
        }
    }
}
