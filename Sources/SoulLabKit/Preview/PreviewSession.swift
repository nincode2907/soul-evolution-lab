import Foundation

/// A running preview of one tree of a project (`scripts/preview.sh`), for the lab's project browser. Unlike `LabShot`, which
/// starts a preview, captures and stops, this one stays up while the owner looks at it, and stops with `stop()` (SIGTERM: the
/// project's script then removes its container and stops its dev server).
public final class PreviewSession: @unchecked Sendable {
    public enum State: Equatable, Sendable {
        case starting
        case ready(URL)
        case failed(String)
        case stopped
    }

    public let projectId: String
    /// The folder the preview runs from: the project's repo or an item's worktree.
    public let tree: String
    /// «main», «#34»: what the owner picked.
    public let label: String
    public let port: Int
    public let logURL: URL
    public var url: URL { URL(string: "http://127.0.0.1:\(port)/")! }

    private let lock = NSLock()
    private var process: Process?
    private var _state: State = .starting
    public var state: State {
        lock.lock(); defer { lock.unlock() }
        return _state
    }

    init(projectId: String, tree: String, label: String, port: Int, logURL: URL) {
        self.projectId = projectId; self.tree = tree; self.label = label; self.port = port; self.logURL = logURL
    }

    /// The first even port of the range with it and the next one free (web, api), skipping `taken`.
    public static func pickPort(in range: ClosedRange<Int>, taken: Set<Int> = [],
                                isListening: (Int) -> Bool = PortProbe.isListening) -> Int? {
        var p = range.lowerBound
        while p + 1 <= range.upperBound {
            if !taken.contains(p), !taken.contains(p + 1), !isListening(p), !isListening(p + 1) { return p }
            p += 2
        }
        return nil
    }

    /// The preview's own data folder (a copy the project's script seeds once), kept between sessions so a restart is quick.
    public static func dataDir(_ paths: LabPaths, projectId: String, label: String) -> URL {
        let safe = label.replacingOccurrences(of: "#", with: "item-").replacingOccurrences(of: "/", with: "-")
        return paths.rootDir.appendingPathComponent("tmp/preview-data/\(projectId)-\(safe)", isDirectory: true)
    }

    // MARK: Orphans

    /// Scripts this app started and still owns. A preview whose app was killed or crashed never got its SIGTERM: its script
    /// keeps the container, the dev server and the ports. Each start writes its pid to `tmp/preview-pids`, and the next start
    /// (or the browser opening) sends SIGTERM to every recorded script this app no longer owns, so its own cleanup runs.
    private static let ownedLock = NSLock()
    private static var owned: Set<Int32> = []

    static func pidFile(_ paths: LabPaths) -> URL {
        paths.rootDir.appendingPathComponent("tmp/preview-pids", isDirectory: false)
    }

    private static func recordedPids(_ paths: LabPaths) -> [Int32] {
        ((try? String(contentsOf: pidFile(paths), encoding: .utf8)) ?? "").split(separator: "\n").compactMap { Int32($0) }
    }

    private static func writePids(_ paths: LabPaths, _ pids: [Int32]) {
        try? FileManager.default.createDirectory(at: pidFile(paths).deletingLastPathComponent(), withIntermediateDirectories: true)
        try? (pids.map(String.init).joined(separator: "\n") + "\n").write(to: pidFile(paths), atomically: true, encoding: .utf8)
    }

    /// True when `pid` runs a project's preview script (a reused pid of another program is left alone).
    static func isPreviewScript(_ pid: Int32) -> Bool {
        guard kill(pid, 0) == 0 else { return false }
        let out = try? ProcessRunner.run(executable: "/bin/ps", arguments: ["-p", "\(pid)", "-o", "command="], timeoutSeconds: 5)
        return out?.stdout.contains(LabShot.previewScript) ?? false
    }

    /// Stops the previews a previous run of the app left behind. Returns how many it stopped.
    @discardableResult
    public static func reapOrphans(_ paths: LabPaths) -> Int {
        ownedLock.lock(); defer { ownedLock.unlock() }
        var keep: [Int32] = []
        var stopped = 0
        for pid in recordedPids(paths) {
            if owned.contains(pid) { keep.append(pid); continue }
            if isPreviewScript(pid) {
                kill(pid, SIGTERM)
                stopped += 1
            }
        }
        writePids(paths, keep)
        return stopped
    }

    /// Tests: act as a new run of the app, which owns none of the recorded scripts.
    static func forgetOwned() {
        ownedLock.lock(); owned.removeAll(); ownedLock.unlock()
    }

    private static func own(_ paths: LabPaths, _ pid: Int32, _ add: Bool) {
        ownedLock.lock(); defer { ownedLock.unlock() }
        var pids = recordedPids(paths).filter { $0 != pid }
        if add { owned.insert(pid); pids.append(pid) } else { owned.remove(pid) }
        writePids(paths, pids)
    }

    public static func start(paths: LabPaths, projectId: String, tree: String, label: String, ports: ClosedRange<Int>,
                             taken: Set<Int> = []) throws -> PreviewSession {
        guard LabShot.isAvailable(repo: tree) else { throw PreviewError.noPreview(tree) }
        if reapOrphans(paths) > 0 { Thread.sleep(forTimeInterval: 2) }
        guard let port = pickPort(in: ports, taken: taken) else { throw PreviewError.noPort(ports) }
        try FileManager.default.createDirectory(at: paths.logsDir, withIntermediateDirectories: true)
        let data = dataDir(paths, projectId: projectId, label: label)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        let log = paths.logsDir.appendingPathComponent("preview-\(projectId)-\(port).log")
        FileManager.default.createFile(atPath: log.path, contents: nil)

        let s = PreviewSession(projectId: projectId, tree: tree, label: label, port: port, logURL: log)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [LabShot.previewScript]
        p.currentDirectoryURL = URL(fileURLWithPath: tree, isDirectory: true)
        let env = ProcessInfo.processInfo.environment
        var e: [String: String] = [
            "PATH": "\(NSHomeDirectory())/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": env["HOME"] ?? NSHomeDirectory(),
            "LANG": env["LANG"] ?? "en_US.UTF-8",
            "PREVIEW_PORT": "\(port)", "PREVIEW_API_PORT": "\(port + 1)", "PREVIEW_DATA_DIR": data.path,
        ]
        if let u = env["USER"] { e["USER"] = u }
        if let t = env["TMPDIR"] { e["TMPDIR"] = t }
        p.environment = e
        let handle = try FileHandle(forWritingTo: log)
        p.standardOutput = handle
        p.standardError = handle
        p.terminationHandler = { [weak s] proc in
            try? handle.close()
            PreviewSession.own(paths, proc.processIdentifier, false)
            guard let s else { return }
            s.lock.lock()
            if s._state != .stopped {
                s._state = .failed("Bản xem thử dừng (exit \(proc.terminationStatus)).")
            }
            s.lock.unlock()
        }
        try p.run()
        s.process = p
        own(paths, p.processIdentifier, true)
        return s
    }

    /// Blocks until the web port answers, the script ends, or `timeout` passes. Call off the main thread.
    @discardableResult
    public func waitReady(timeout: TimeInterval = 900, isListening: (Int) -> Bool = PortProbe.isListening) -> State {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let st = state
            if st != .starting { return st }
            if isListening(port) {
                lock.lock()
                if _state == .starting { _state = .ready(url) }
                let now = _state
                lock.unlock()
                return now
            }
            Thread.sleep(forTimeInterval: 1)
        }
        lock.lock()
        if _state == .starting { _state = .failed("Quá \(Int(timeout / 60)) phút mà bản xem thử chưa mở.") }
        let now = _state
        lock.unlock()
        return now
    }

    public func stop() {
        lock.lock()
        _state = .stopped
        let p = process
        lock.unlock()
        if let p, p.isRunning { p.terminate() }
    }

    /// The last lines of the script's output: what the owner reads while it builds or after it failed.
    public func logTail(lines: Int = 12) -> String {
        let text = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        return text.split(separator: "\n", omittingEmptySubsequences: true).suffix(lines).joined(separator: "\n")
    }
}

public enum PreviewError: LocalizedError {
    case noPreview(String)
    case noPort(ClosedRange<Int>)

    public var errorDescription: String? {
        switch self {
        case .noPreview(let tree): return "Cây mã \(tree) chưa có \(LabShot.previewScript): chưa dựng được bản xem thử."
        case .noPort(let r): return "Hết cổng trống trong \(r.lowerBound)–\(r.upperBound) cho bản xem thử."
        }
    }
}
