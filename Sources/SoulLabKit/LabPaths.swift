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
    /// The lab stopped it at its deadline (its exit code is then the signal's, not the program's).
    public var timedOut: Bool = false
}

/// The way back into a running process for `ProcessRunner.run(onStdoutLine:)`: answer on its stdin, close the stdin
/// when the conversation is over, and add a line of the lab's own to the live log.
public final class ProcessChannel: @unchecked Sendable {
    private let lock = NSLock()
    private var input: FileHandle?
    private let log: (Data) -> Void

    init(input: FileHandle?, log: @escaping (Data) -> Void) {
        self.input = input
        self.log = log
        // A write to a process that already ended must fail quietly, not end the app with SIGPIPE.
        signal(SIGPIPE, SIG_IGN)
    }

    /// Writes one line (a newline is added). Does nothing once the input is closed or the process is gone.
    public func send(line: String) {
        lock.lock(); defer { lock.unlock() }
        guard let input else { return }
        do { try input.write(contentsOf: Data((line + "\n").utf8)) } catch { self.input = nil }
    }

    public func closeInput() {
        lock.lock(); defer { lock.unlock() }
        try? input?.close()
        input = nil
    }

    /// One line of the lab's own in the live log («[My Lab] …»), between the process's lines.
    public func note(_ text: String) {
        log(Data(("[My Lab] " + text + "\n").utf8))
    }
}

public enum ProcessRunner {
    private static let lock = NSLock()
    private static var runningProcesses: [ObjectIdentifier: Process] = [:]

    /// Runs a subprocess with a sanitized environment and optional real-time log file streaming.
    /// With `onStdoutLine`, stdin stays open after `stdinText` and every whole stdout line is handed over with a channel
    /// to answer on (the claude permission conversation); the handler closes the input when the conversation ends.
    public static func run(
        executable: String,
        arguments: [String],
        cwd: String? = nil,
        stdinText: String? = nil,
        extraEnv: [String: String] = [:],
        timeoutSeconds: Double = 60,
        liveLogURL: URL? = nil,
        killGraceSeconds: Double = ProcessRunner.killGraceSeconds,
        onStdoutLine: ((String, ProcessChannel) -> Void)? = nil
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
            "PATH": "\(NSHomeDirectory())/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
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
        // The handle is read under the lock: a permission answer can add a note while the run is closing the log.
        func appendLog(_ chunk: Data) {
            guard !chunk.isEmpty else { return }
            logLock.lock(); defer { logLock.unlock() }
            try? logHandle?.write(contentsOf: chunk)
        }

        // Woken the moment the process ends. The old loop polled every 50 ms and then called `waitUntilExit()`, which spins the run loop:
        // each `git rev-parse` cost ~120 ms instead of ~16 ms, and called from a SwiftUI body it re-entered the view update and aborted.
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }

        // Set once, before the readers start: they capture it.
        let channel: ProcessChannel?
        if onStdoutLine != nil {
            let inPipe = Pipe()
            process.standardInput = inPipe
            try process.run()
            let key = ObjectIdentifier(process)
            lock.lock(); runningProcesses[key] = process; lock.unlock()
            let ch = ProcessChannel(input: inPipe.fileHandleForWriting, log: appendLog)
            if let stdinText { ch.send(line: stdinText) }
            channel = ch
        } else if let stdinText {
            let inPipe = Pipe()
            process.standardInput = inPipe
            try process.run()
            let key = ObjectIdentifier(process)
            lock.lock(); runningProcesses[key] = process; lock.unlock()
            if let data = stdinText.data(using: .utf8) {
                inPipe.fileHandleForWriting.write(data)
            }
            try? inPipe.fileHandleForWriting.close()
            channel = nil
        } else {
            channel = nil
            try process.run()
            let key = ObjectIdentifier(process)
            lock.lock(); runningProcesses[key] = process; lock.unlock()
        }

        let start = Date()
        let key = ObjectIdentifier(process)
        defer {
            lock.lock(); runningProcesses.removeValue(forKey: key); lock.unlock()
            channel?.closeInput()
            logLock.lock(); try? logHandle?.close(); logHandle = nil; logLock.unlock()
        }

        // Read pipes concurrently in chunks so liveLogURL streams in real time
        var outData = Data()
        var errData = Data()
        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let fh = outPipe.fileHandleForReading
            var pending = Data()
            while true {
                let chunk = fh.availableData
                if chunk.isEmpty { break }
                outData.append(chunk)
                appendLog(chunk)
                guard let onStdoutLine, let channel else { continue }
                pending.append(chunk)
                while let nl = pending.firstIndex(of: 0x0A) {
                    let line = String(decoding: pending[pending.startIndex..<nl], as: UTF8.self)
                    pending.removeSubrange(pending.startIndex...nl)
                    if !line.isEmpty { onStdoutLine(line, channel) }
                }
            }
            if let onStdoutLine, let channel, !pending.isEmpty {
                onStdoutLine(String(decoding: pending, as: UTF8.self), channel)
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
        // The whole tree, read before the shell dies: `sh scripts/build-app.sh` → swift-build → swift-frontend. Killing only the shell
        // left the compiler running for half an hour with the `.build` lock and gigabytes of memory (#26, 09/12/2026).
        var tree: [pid_t] = []
        var finished = false
        while !finished {
            let now = Date()
            var wait: TimeInterval = 1
            if let t = terminatedAt {
                let left = killGraceSeconds - now.timeIntervalSince(t)
                if left <= 0 {
                    appendLog(Data("[My Lab] Tiến trình không chịu dừng sau \(Int(killGraceSeconds)) giây: buộc dừng (SIGKILL).\n".utf8))
                    for pid in tree + [process.processIdentifier] { kill(pid, SIGKILL) }
                    break
                }
                wait = min(wait, left)
            } else if now >= deadline {
                appendLog(Data("\n[My Lab] Hết giờ \(Int(timeoutSeconds)) giây: dừng tiến trình.\n".utf8))
                tree = descendants(of: process.processIdentifier)
                process.terminate()
                for pid in tree { kill(pid, SIGTERM) }
                terminatedAt = now
                wait = min(wait, killGraceSeconds)
            } else {
                wait = min(wait, deadline.timeIntervalSince(now))
            }
            if exited.wait(timeout: .now() + wait) == .success { finished = true }
        }
        // After a SIGKILL the end follows at once; never block on a process that did not report it.
        if !finished { _ = exited.wait(timeout: .now() + 5) }
        // The shell may end at SIGTERM while a child ignores it: no child outlives a run that was stopped.
        if terminatedAt != nil {
            let left = tree.filter { kill($0, 0) == 0 }
            if !left.isEmpty {
                DispatchQueue.global().asyncAfter(deadline: .now() + killGraceSeconds) { for pid in left { kill(pid, SIGKILL) } }
            }
        }
        _ = group.wait(timeout: .now() + 5)

        let durationMs = Int(Date().timeIntervalSince(start) * 1000)
        return CommandOutput(
            exitCode: process.isRunning ? 137 : process.terminationStatus,
            stdout: String(data: outData, encoding: .utf8) ?? "",
            stderr: String(data: errData, encoding: .utf8) ?? "",
            durationMs: durationMs,
            timedOut: terminatedAt != nil
        )
    }

    /// Time a process gets between SIGTERM and SIGKILL.
    public static let killGraceSeconds: Double = 10

    public static func terminateAllRunning() {
        lock.lock()
        let procs = Array(runningProcesses.values)
        lock.unlock()
        var children: [pid_t] = []
        for p in procs where p.isRunning {
            children += descendants(of: p.processIdentifier)
            p.terminate()
        }
        for pid in children { kill(pid, SIGTERM) }
        // The owner pressed Stop: a CLI that ignores SIGTERM must not keep the run going.
        DispatchQueue.global().asyncAfter(deadline: .now() + killGraceSeconds) {
            for p in procs where p.isRunning { kill(p.processIdentifier, SIGKILL) }
            for pid in children where kill(pid, 0) == 0 { kill(pid, SIGKILL) }
        }
    }

    /// Every process under `pid` (children, their children…), deepest last.
    public static func descendants(of pid: pid_t) -> [pid_t] {
        var out: [pid_t] = []
        var queue = [pid]
        while let parent = queue.popLast() {
            var buffer = [pid_t](repeating: 0, count: 256)
            let bytes = proc_listchildpids(parent, &buffer, Int32(buffer.count * MemoryLayout<pid_t>.size))
            guard bytes > 0 else { continue }
            // The call returns a count of pids on some systems and a byte size on others: take whichever fits the buffer.
            let n = Int(bytes) <= buffer.count ? Int(bytes) : Int(bytes) / MemoryLayout<pid_t>.size
            for child in buffer.prefix(n) where child > 0 && !out.contains(child) {
                out.append(child)
                queue.append(child)
            }
        }
        return out
    }
}
