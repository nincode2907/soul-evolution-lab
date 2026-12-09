import Foundation

/// What the AI that writes code may do beyond editing files in its worktree (running commands, fetching pages…).
/// Read-only roles never change: they keep Read, Grep and Glob only.
public enum WorkerPermissionMode: String, CaseIterable, Codable, Sendable, Identifiable {
    /// Every action Claude may not take on its own waits for the owner: Enter allows it, Esc refuses it.
    case ask
    /// Every action is allowed without asking; each one is written to the permission log.
    case full

    public var id: String { rawValue }
    public static let settingKey = "worker_permission_mode"
    public static let `default`: WorkerPermissionMode = .ask

    public var label: String {
        switch self {
        case .ask: return "Hỏi từng lần"
        case .full: return "Toàn quyền, có ghi log"
        }
    }

    public static func load(_ db: LabDatabase) -> WorkerPermissionMode {
        db.getSetting(key: settingKey).flatMap(WorkerPermissionMode.init(rawValue:)) ?? .default
    }
}

/// One action a running worker asks the owner about.
public struct PermissionRequest: Identifiable, Sendable, Equatable {
    public let id: UUID
    /// The run it belongs to: when the run ends its questions go away.
    public let runId: UUID
    public let projectId: String
    public let itemId: Int64
    public let role: WorkerRole
    public let toolName: String
    /// What the action is, as the owner reads it: the command, the file, the address.
    public let summary: String
    /// Why the tool says it needs approval, and the description Claude gave the action.
    public let reason: String
    public let description: String
    public let createdAt: Date
    /// The words «Luôn cho phép trong lượt này» would allow (`cargo`, `npm`), empty when the action has none.
    public let similarKey: String

    public init(id: UUID = UUID(), runId: UUID, projectId: String, itemId: Int64, role: WorkerRole, toolName: String,
                summary: String, reason: String, description: String, createdAt: Date = Date(), similarKey: String) {
        self.id = id; self.runId = runId; self.projectId = projectId; self.itemId = itemId; self.role = role
        self.toolName = toolName; self.summary = summary; self.reason = reason; self.description = description
        self.createdAt = createdAt; self.similarKey = similarKey
    }
}

public enum PermissionAnswer: Sendable, Equatable {
    case allow
    /// Allow this and every later action of the same kind until the run ends.
    case allowSimilar
    case deny(String)
}

/// Carries a worker's question from its run (a background thread) to whoever shows it (the app), and the answer back.
/// Without a presenter (tests, no window) every question is refused at once, as before.
public final class PermissionBroker: @unchecked Sendable {
    public static let shared = PermissionBroker()

    /// Shows a new question. Called off the main thread.
    public var presenter: (@Sendable (PermissionRequest) -> Void)?
    /// Takes a question off screen: answered, timed out, or its run ended.
    public var dismisser: (@Sendable (UUID) -> Void)?

    private final class Waiter {
        let request: PermissionRequest
        let done = DispatchSemaphore(value: 0)
        var answer: PermissionAnswer?
        init(_ r: PermissionRequest) { request = r }
    }

    private let lock = NSLock()
    private var waiters: [UUID: Waiter] = [:]
    /// Runs that ended: a question that arrives after its run (the reader thread can lag behind) is refused at once.
    private var endedRuns: Set<UUID> = []

    public init() {}

    /// Blocks the calling thread until the owner answers, the run ends, or `timeout` passes (then: refused).
    public func ask(_ request: PermissionRequest, timeout: TimeInterval) -> PermissionAnswer {
        guard let presenter else {
            return .deny("My Lab không có cửa sổ nào để hỏi sếp, nên từ chối.")
        }
        let w = Waiter(request)
        lock.lock()
        if endedRuns.contains(request.runId) {
            lock.unlock()
            return .deny("Lượt chạy đã kết thúc.")
        }
        waiters[request.id] = w
        lock.unlock()
        presenter(request)
        let waited = w.done.wait(timeout: .now() + timeout)
        lock.lock()
        waiters.removeValue(forKey: request.id)
        let answer = w.answer
        lock.unlock()
        dismisser?(request.id)
        if waited == .timedOut || answer == nil {
            return .deny("Sếp chưa trả lời trong \(Int(timeout / 60)) phút nên lệnh này bị từ chối. Làm tiếp phần không cần lệnh này, hoặc ghi rõ trong báo cáo rằng nó chưa được chạy.")
        }
        return answer!
    }

    /// The owner's answer. Ignored when the question is no longer waiting.
    public func answer(_ id: UUID, _ answer: PermissionAnswer) {
        lock.lock(); defer { lock.unlock() }
        guard let w = waiters[id], w.answer == nil else { return }
        w.answer = answer
        w.done.signal()
    }

    /// The run ended: its open questions are refused and leave the screen.
    public func cancel(runId: UUID) {
        lock.lock()
        endedRuns.insert(runId)
        let open = waiters.values.filter { $0.request.runId == runId && $0.answer == nil }
        for w in open {
            w.answer = .deny("Lượt chạy đã kết thúc.")
            w.done.signal()
        }
        lock.unlock()
    }

    public var openRequestCount: Int {
        lock.lock(); defer { lock.unlock() }
        return waiters.count
    }
}

/// `~/.soul-lab/logs/permissions.log`: one readable line per action that needed permission, whatever the mode,
/// so a run in full mode can be checked afterwards.
public enum PermissionAudit {
    private static let lock = NSLock()

    public static func logURL(_ paths: LabPaths) -> URL {
        paths.logsDir.appendingPathComponent("permissions.log")
    }

    public static func line(date: Date = Date(), request: PermissionRequest, mode: WorkerPermissionMode, decision: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let summary = request.summary.replacingOccurrences(of: "\n", with: " ⏎ ")
        return "\(f.string(from: date))\t\(request.projectId) #\(request.itemId) \(request.role.rawValue)\t[\(mode.label)]\t\(request.toolName)\t\(summary)\t→ \(decision)"
    }

    public static func append(_ line: String, paths: LabPaths) {
        lock.lock(); defer { lock.unlock() }
        let url = logURL(paths)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let h = try? FileHandle(forWritingTo: url) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: Data((line + "\n").utf8))
    }
}

/// The SDK side of `claude -p --input-format stream-json --permission-prompt-tool stdio`: the prompt goes in as a user
/// message, each `can_use_tool` control request is answered on stdin, and stdin closes after the `result` line.
/// Checked against claude on 08/12/2026: allow runs the tool, deny hands the message to Claude as the tool's error.
public final class ClaudePermissionHost: @unchecked Sendable {
    public let runId = UUID()
    /// Read at each question: switching to full mode in the middle of a run applies to the rest of that run.
    let modeProvider: () -> WorkerPermissionMode
    var mode: WorkerPermissionMode { modeProvider() }
    let projectId: String
    let itemId: Int64
    let role: WorkerRole
    let paths: LabPaths
    let broker: PermissionBroker
    let ownerTimeout: TimeInterval
    private let lock = NSLock()
    private var allowedSimilar: Set<String> = []

    public convenience init(mode: WorkerPermissionMode, projectId: String, itemId: Int64, role: WorkerRole, paths: LabPaths,
                            broker: PermissionBroker = .shared, ownerTimeout: TimeInterval = 15 * 60) {
        self.init(modeProvider: { mode }, projectId: projectId, itemId: itemId, role: role, paths: paths, broker: broker, ownerTimeout: ownerTimeout)
    }

    public init(modeProvider: @escaping () -> WorkerPermissionMode, projectId: String, itemId: Int64, role: WorkerRole, paths: LabPaths,
                broker: PermissionBroker = .shared, ownerTimeout: TimeInterval = 15 * 60) {
        self.modeProvider = modeProvider; self.projectId = projectId; self.itemId = itemId; self.role = role; self.paths = paths
        self.broker = broker; self.ownerTimeout = ownerTimeout
    }

    /// The first stdin line: the prompt as a user message.
    public static func userMessageLine(_ prompt: String) -> String {
        let obj: [String: Any] = ["type": "user", "message": ["role": "user", "content": prompt]]
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// Handles one stdout line of the run.
    public func handle(line: String, channel: ProcessChannel) {
        guard line.first == "{", let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return }
        switch obj["type"] as? String {
        case "result":
            channel.closeInput()
        case "control_request":
            guard let requestId = obj["request_id"] as? String, let req = obj["request"] as? [String: Any] else { return }
            if req["subtype"] as? String == "can_use_tool" {
                let response = decide(req)
                channel.note(response.note)
                channel.send(line: Self.controlResponse(requestId: requestId, allow: response.allow, input: req["input"], message: response.message))
            } else {
                // Unknown requests get an error answer so the CLI never waits on us.
                channel.send(line: Self.controlError(requestId: requestId, message: "My Lab không xử lý yêu cầu \(req["subtype"] as? String ?? "?")."))
            }
        default:
            break
        }
    }

    struct Decision { let allow: Bool; let message: String; let note: String }

    func decide(_ req: [String: Any]) -> Decision {
        let request = Self.request(from: req, runId: runId, projectId: projectId, itemId: itemId, role: role)
        let action = "\(request.toolName) «\(request.summary.prefix(160))»"
        let mode = self.mode
        func record(_ decision: String, as m: WorkerPermissionMode? = nil) {
            PermissionAudit.append(PermissionAudit.line(request: request, mode: m ?? mode, decision: decision), paths: paths)
        }
        if mode == .full {
            record("cho phép (toàn quyền)")
            return Decision(allow: true, message: "", note: "Quyền: \(action) → cho phép (toàn quyền, đã ghi log)")
        }
        lock.lock()
        let similarAllowed = !request.similarKey.isEmpty && Self.covered(request.similarKey, by: allowedSimilar)
        lock.unlock()
        if similarAllowed {
            record("cho phép (sếp đã cho phép loại này trong lượt)")
            return Decision(allow: true, message: "", note: "Quyền: \(action) → cho phép (cùng loại sếp đã duyệt)")
        }
        switch broker.ask(request, timeout: ownerTimeout) {
        case .allow where self.mode == .full:
            // The owner switched to full mode while this question was open.
            record("cho phép (sếp chuyển sang toàn quyền)", as: .full)
            return Decision(allow: true, message: "", note: "Quyền: \(action) → cho phép (sếp chuyển sang toàn quyền)")
        case .allow:
            record("sếp cho phép")
            return Decision(allow: true, message: "", note: "Quyền: \(action) → sếp cho phép")
        case .allowSimilar:
            lock.lock(); allowedSimilar.formUnion(request.similarKey.split(separator: " ").map(String.init)); lock.unlock()
            record("sếp cho phép, cả loại «\(request.similarKey)» trong lượt")
            return Decision(allow: true, message: "", note: "Quyền: \(action) → sếp cho phép, cả loại «\(request.similarKey)» trong lượt này")
        case .deny(let why):
            record("từ chối: \(why)")
            return Decision(allow: false, message: why, note: "Quyền: \(action) → từ chối (\(why))")
        }
    }

    /// Every command word of a similar-key must already be allowed.
    static func covered(_ key: String, by allowed: Set<String>) -> Bool {
        let words = key.split(separator: " ").map(String.init)
        return !words.isEmpty && words.allSatisfy(allowed.contains)
    }

    static func request(from req: [String: Any], runId: UUID, projectId: String, itemId: Int64, role: WorkerRole) -> PermissionRequest {
        let tool = req["tool_name"] as? String ?? "?"
        let input = req["input"] as? [String: Any] ?? [:]
        let summary = ["command", "file_path", "url", "path", "pattern", "notebook_path"].compactMap { input[$0] as? String }.first
            ?? (try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) }
            ?? ""
        let description = (input["description"] as? String) ?? (req["description"] as? String) ?? ""
        let key: String
        switch tool {
        case "Bash": key = isPlainCommandLine(summary) ? commandWords(summary).joined(separator: " ") : ""
        case "WebFetch", "WebSearch": key = tool
        default: key = ""   // writes outside the worktree and other tools are asked every time
        }
        return PermissionRequest(runId: runId, projectId: projectId, itemId: itemId, role: role, toolName: tool, summary: summary,
                                 reason: req["decision_reason"] as? String ?? "", description: description, similarKey: key)
    }

    /// Programs that run other code given as arguments: allowing them «by kind» would allow anything.
    static let launchers: Set<String> = ["eval", "exec", "sh", "bash", "zsh", "dash", "fish", "env", "xargs", "sudo", "su", "source", ".",
                                         "command", "builtin", "nohup", "time", "timeout", "nice", "osascript", "python", "python3",
                                         "node", "perl", "ruby", "find", "awk", "git", "watch", "parallel", "open"]

    /// Only simple command lines may be covered by «Luôn cho phép trong lượt này»: no substitution, no redirection to a file,
    /// no subshell or brace group, no program that runs code from its arguments. Anything else is asked every time.
    public static func isPlainCommandLine(_ command: String) -> Bool {
        let stripped = command.replacingOccurrences(of: #"[0-9]*(>&|&>|<&)[0-9-]*"#, with: " ", options: .regularExpression)
        for bad in ["$(", "`", "<(", ">(", ">", "<", "{", "}", "(", ")", "\\", "${"] where stripped.contains(bad) {
            return false
        }
        let words = commandWords(command)
        return !words.isEmpty && words.allSatisfy { !launchers.contains($0) && !$0.contains("/") && !$0.contains("$") }
    }

    /// The program of each part of a shell line: `cd server && cargo check | head` → [cd, cargo, head].
    /// Allowing «similar» commands allows these programs, so `cd x && rm -rf y` still asks because of `rm`.
    public static func commandWords(_ command: String) -> [String] {
        var words: [String] = []
        let separators = CharacterSet(charactersIn: "&|;\n")
        // `2>&1`, `>&2`, `&>` are redirections, not a second command.
        let plain = command.replacingOccurrences(of: #"[0-9]*(>&|&>|<&)[0-9-]*"#, with: " ", options: .regularExpression)
        for part in plain.components(separatedBy: separators) {
            let tokens = part.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            // Skip `VAR=value` before the program.
            guard let program = tokens.first(where: { !$0.contains("=") || $0.hasPrefix("-") }) else { continue }
            let name = program.trimmingCharacters(in: CharacterSet(charactersIn: "()"))
            if !name.isEmpty, !words.contains(name) { words.append(name) }
        }
        return words
    }

    static func controlResponse(requestId: String, allow: Bool, input: Any?, message: String) -> String {
        let body: [String: Any] = allow
            ? ["behavior": "allow", "updatedInput": input ?? [String: Any]()]
            : ["behavior": "deny", "message": message]
        return json(["type": "control_response", "response": ["subtype": "success", "request_id": requestId, "response": body]])
    }

    static func controlError(requestId: String, message: String) -> String {
        json(["type": "control_response", "response": ["subtype": "error", "request_id": requestId, "error": message]])
    }

    private static func json(_ obj: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}
