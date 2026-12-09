import Foundation

/// Telegram bot settings, kept in `~/.soul-lab/secrets/telegram.json` (0600), never in a repo.
public struct TelegramConfig: Codable, Equatable, Sendable {
    public var token: String
    /// The owner's Telegram user id: the only account the bot listens to and writes to (a private chat's id is the user id).
    public var ownerId: Int64
    public var enabled: Bool
    /// Commands and log lines (which can hold code) may be sent. Projects set to deny_all never send them.
    public var sendDetails: Bool

    public init(token: String = "", ownerId: Int64 = 0, enabled: Bool = false, sendDetails: Bool = true) {
        self.token = token; self.ownerId = ownerId; self.enabled = enabled; self.sendDetails = sendDetails
    }

    public var isUsable: Bool { enabled && !token.isEmpty && ownerId != 0 }

    public static func url(_ paths: LabPaths) -> URL { paths.secretsDir.appendingPathComponent("telegram.json") }

    public static func load(_ paths: LabPaths) -> TelegramConfig {
        guard let data = try? Data(contentsOf: url(paths)),
              let c = try? JSONDecoder().decode(TelegramConfig.self, from: data) else { return TelegramConfig() }
        return c
    }

    public func save(_ paths: LabPaths) throws {
        try paths.ensureDirectories()
        let data = try JSONEncoder().encode(self)
        let u = Self.url(paths)
        try data.write(to: u, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path)
    }

    /// Whether a project's commands and logs may leave through Telegram.
    public func mayShowDetails(of project: Project?) -> Bool {
        sendDetails && project?.dataPolicy != .denyAll
    }
}

/// One update from `getUpdates`, reduced to what the lab uses.
public enum TelegramUpdate: Equatable, Sendable {
    case message(updateId: Int64, chatId: Int64, fromId: Int64, messageId: Int64, text: String, replyTo: Int64?)
    case callback(updateId: Int64, queryId: String, chatId: Int64, fromId: Int64, messageId: Int64, data: String)
    case other(updateId: Int64)

    public var updateId: Int64 {
        switch self {
        case .message(let u, _, _, _, _, _), .callback(let u, _, _, _, _, _), .other(let u): return u
        }
    }

    public var fromId: Int64? {
        switch self {
        case .message(_, _, let f, _, _, _), .callback(_, _, _, let f, _, _): return f
        case .other: return nil
        }
    }

    public static func parse(_ obj: [String: Any]) -> TelegramUpdate? {
        guard let updateId = int64(obj["update_id"]) else { return nil }
        if let m = obj["message"] as? [String: Any] {
            guard let chat = int64((m["chat"] as? [String: Any])?["id"]), let from = int64((m["from"] as? [String: Any])?["id"]),
                  let mid = int64(m["message_id"]) else { return .other(updateId: updateId) }
            let reply = int64((m["reply_to_message"] as? [String: Any])?["message_id"])
            return .message(updateId: updateId, chatId: chat, fromId: from, messageId: mid, text: m["text"] as? String ?? "", replyTo: reply)
        }
        if let q = obj["callback_query"] as? [String: Any] {
            let msg = q["message"] as? [String: Any]
            guard let qid = q["id"] as? String, let from = int64((q["from"] as? [String: Any])?["id"]),
                  let chat = int64((msg?["chat"] as? [String: Any])?["id"]), let mid = int64(msg?["message_id"]) else {
                return .other(updateId: updateId)
            }
            return .callback(updateId: updateId, queryId: qid, chatId: chat, fromId: from, messageId: mid, data: q["data"] as? String ?? "")
        }
        return .other(updateId: updateId)
    }

    static func int64(_ v: Any?) -> Int64? {
        if let i = v as? Int64 { return i }
        if let i = v as? Int { return Int64(i) }
        if let n = v as? NSNumber { return n.int64Value }
        return nil
    }
}

/// Text commands the owner types.
public enum TelegramCommand: Equatable, Sendable {
    case help
    case status
    /// `/log` (the run going on now), `/log 30` (ticket #30), `/log 30 50` (its last 50 lines).
    case log(itemId: Int64?, lines: Int)
    case stop
    case resume
    /// The menu: projects → tickets → one ticket with its buttons.
    case projects
    /// Tickets waiting for the owner, every project.
    case waiting
    /// `/t 30`: the card of ticket #30.
    case ticket(Int64)
    /// `/bac 31 3 5 lý do`: the owner sets points of the current review aside (the next round leaves them); `/giu 31 3`: keeps them.
    case points(itemId: Int64, PointDecision)
    case unknown(String)

    /// nil for text that is not a command (a reply with words for the AI, for instance).
    public static func parse(_ text: String) -> TelegramCommand? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch t {
        case "📂 Dự án": return .projects
        case "🟡 Chờ sếp": return .waiting
        case "📊 Trạng thái": return .status
        default: break
        }
        guard t.hasPrefix("/") else { return nil }
        let parts = t.split(whereSeparator: \.isWhitespace).map(String.init)
        // `/status@MyLabBot` in a group carries the bot's name.
        let name = parts[0].dropFirst().split(separator: "@").first.map(String.init)?.lowercased() ?? ""
        switch name {
        case "start", "help": return .help
        case "status": return .status
        case "stop": return .stop
        case "resume": return .resume
        case "menu", "projects", "p": return .projects
        case "tickets", "cho", "waiting": return .waiting
        case "t", "ticket":
            guard parts.count > 1, let n = Int64(parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "#"))) else { return .waiting }
            return .ticket(n)
        case "bac", "bác", "giu", "giữ":
            guard parts.count > 2, let n = Int64(parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "#"))),
                  let d = PointDecision.parse((name.hasPrefix("b") ? "bác " : "giữ ") + parts.dropFirst(2).joined(separator: " ")) else { return .unknown(name) }
            return .points(itemId: n, d)
        case "log":
            let item = parts.count > 1 ? Int64(parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "#"))) : nil
            let lines = parts.count > 2 ? Int(parts[2]) ?? 25 : 25
            return .log(itemId: item, lines: max(5, min(lines, 80)))
        default: return .unknown(name)
        }
    }

    /// The «/» menu of the bot (`setMyCommands`).
    public static let menu: [(command: String, description: String)] = [
        ("menu", "📂 Dự án và ticket"),
        ("tickets", "🟡 Ticket đang chờ sếp"),
        ("status", "📊 Việc đang chạy, chi phí"),
        ("log", "📜 Log lượt đang chạy (/log 30: ticket #30)"),
        ("bac", "✋ Bác ý review: /bac 31 3 5 lý do"),
        ("giu", "↩️ Giữ lại ý đã bác: /giu 31 3"),
        ("stop", "⛔️ DỪNG KHẨN mọi tiến trình"),
        ("resume", "▶️ Gỡ DỪNG"),
        ("help", "❔ Cách dùng"),
    ]

    /// The keys kept under the message box (a reply keyboard): pressing one sends its text.
    public static let keys: [[String]] = [["📂 Dự án", "🟡 Chờ sếp"], ["📊 Trạng thái"]]

    public static let helpText = """
    📱 My Lab trên điện thoại: theo dõi và quyết nhanh. Việc phức tạp làm trên máy.

    📂 Dự án → ticket → nút duyệt, làm vòng sau, merge
    🟡 Chờ sếp: ticket cần sếp quyết
    📊 Trạng thái: việc đang chạy, chi phí
    /log 30: log ticket #30 · /t 30: thẻ ticket #30
    /stop: DỪNG KHẨN · /resume: gỡ DỪNG

    💬 Trả lời (reply) tin báo của một ticket bằng chữ: lời đó thành ý của sếp cho bước sau.
    ✋ Ý review: bấm «📋 Các ý», bấm ✋ để bác. Reply tin danh sách «3 5 lý do» để bác kèm lý do, «giữ 3» để giữ lại.
       Hoặc lệnh /bac 31 3 lý do · /giu 31 3.
    """
}

/// The owner's word on points of a review, typed on the phone: «3», «3 5 đã có test», «bác 2,4: ngoài phạm vi», «giữ 3».
public struct PointDecision: Equatable, Sendable {
    public var indexes: [Int]
    /// true: set aside (the next round leaves them); false: kept (open again).
    public var reject: Bool
    public var reason: String

    public init(indexes: [Int], reject: Bool, reason: String = "") {
        self.indexes = indexes; self.reject = reject; self.reason = reason
    }

    public static func parse(_ text: String) -> PointDecision? {
        var rest = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        let folded = rest.lowercased().folding(options: [.diacriticInsensitive], locale: Locale(identifier: "vi"))
            .replacingOccurrences(of: "đ", with: "d")
        var reject = true
        for (word, isReject) in [("mo lai", false), ("giu", false), ("mo", false), ("bac", true), ("bo", true)] where folded.hasPrefix(word) {
            // A whole word only: «bỏ» yes, «bot» no.
            let after = folded.dropFirst(word.count).first
            guard after == nil || after == " " || after == ":" || after!.isNumber else { continue }
            reject = isReject
            rest = rest.dropFirst(word.count)
            break
        }
        var indexes: [Int] = []
        var i = rest.startIndex
        // Numbers at the head, apart by spaces, commas or «và»; what follows is the reason.
        while i < rest.endIndex {
            let tail = rest[i...]
            if let c = tail.first, c == " " || c == "," || c == "#" { i = rest.index(after: i); continue }
            if tail.lowercased().hasPrefix("và ") || tail.lowercased().hasPrefix("va ") { i = rest.index(i, offsetBy: 3); continue }
            let digits = tail.prefix { $0.isNumber }
            guard !digits.isEmpty, let n = Int(digits) else { break }
            if !indexes.contains(n) { indexes.append(n) }
            i = rest.index(i, offsetBy: digits.count)
        }
        guard !indexes.isEmpty else { return nil }
        let reason = rest[i...].trimmingCharacters(in: CharacterSet(charactersIn: " :-–—.,").union(.whitespacesAndNewlines))
        return PointDecision(indexes: indexes, reject: reject, reason: reject ? reason : "")
    }
}

/// What a button carries (`callback_data`, at most 64 bytes).
public enum TelegramAction: Equatable, Sendable {
    case permission(UUID, Kind)
    case approvePlanAndCode(Int64)
    case nextRound(Int64)
    case mergeAsk(Int64)
    case mergeConfirm(Int64)
    case cancel
    case projects
    case waiting
    case project(String)
    case ticket(Int64)
    case log(Int64)
    case planText(Int64)
    case reviewText(Int64)
    /// Builds the packet planning would send and asks to confirm (the phone's version of the packet preview).
    case planPrepare(Int64)
    case planRun(Int64)
    case packetText(Int64)
    /// Code round 1 of an approved plan, or carry on after a failed run.
    case codeContinue(Int64)
    /// The whole review text (the short digest is the default).
    case reviewFull(Int64)
    /// The points of the current review, one button each to set aside or keep.
    case points(Int64)
    /// Set point `index` of review `reviewId` of ticket `itemId` aside (`reject`) or keep it.
    case point(itemId: Int64, reviewId: Int64, index: Int, reject: Bool)

    public enum Kind: String, Sendable { case allow = "a", similar = "s", deny = "d", full = "f" }

    public var data: String {
        switch self {
        case .permission(let id, let k): return "p:\(id.uuidString):\(k.rawValue)"
        case .approvePlanAndCode(let i): return "plan:\(i)"
        case .nextRound(let i): return "next:\(i)"
        case .mergeAsk(let i): return "merge:\(i)"
        case .mergeConfirm(let i): return "mergeok:\(i)"
        case .cancel: return "cancel"
        case .projects: return "home"
        case .waiting: return "wait"
        case .project(let id): return "pj:\(id)"
        case .ticket(let i): return "it:\(i)"
        case .log(let i): return "log:\(i)"
        case .planText(let i): return "plantx:\(i)"
        case .reviewText(let i): return "revtx:\(i)"
        case .planPrepare(let i): return "kh:\(i)"
        case .planRun(let i): return "khrun:\(i)"
        case .packetText(let i): return "goi:\(i)"
        case .codeContinue(let i): return "code:\(i)"
        case .reviewFull(let i): return "revfull:\(i)"
        case .points(let i): return "pts:\(i)"
        case .point(let i, let r, let n, let reject): return "\(reject ? "ptx" : "pto"):\(i):\(r):\(n)"
        }
    }

    public static func parse(_ data: String) -> TelegramAction? {
        if data.hasPrefix("pj:") {
            let id = String(data.dropFirst(3))
            return id.isEmpty ? nil : .project(id)
        }
        let parts = data.split(separator: ":").map(String.init)
        guard let head = parts.first else { return nil }
        if head == "cancel" { return .cancel }
        if head == "home" { return .projects }
        if head == "wait" { return .waiting }
        if head == "p", parts.count == 3, let id = UUID(uuidString: parts[1]), let k = Kind(rawValue: parts[2]) { return .permission(id, k) }
        if head == "ptx" || head == "pto", parts.count == 4, let i = Int64(parts[1]), let r = Int64(parts[2]), let n = Int(parts[3]) {
            return .point(itemId: i, reviewId: r, index: n, reject: head == "ptx")
        }
        guard parts.count == 2, let n = Int64(parts[1]) else { return nil }
        switch head {
        case "plan": return .approvePlanAndCode(n)
        case "next": return .nextRound(n)
        case "merge": return .mergeAsk(n)
        case "mergeok": return .mergeConfirm(n)
        case "it": return .ticket(n)
        case "log": return .log(n)
        case "plantx": return .planText(n)
        case "revtx": return .reviewText(n)
        case "kh": return .planPrepare(n)
        case "khrun": return .planRun(n)
        case "goi": return .packetText(n)
        case "code": return .codeContinue(n)
        case "revfull": return .reviewFull(n)
        case "pts": return .points(n)
        default: return nil
        }
    }
}

/// Ticket state changes worth a message to the owner, found by comparing two readings of the tickets.
public enum ItemWatch {
    public struct Event: Equatable, Sendable {
        public let item: ImprovementItem
        public let from: ItemState
        public init(item: ImprovementItem, from: ItemState) { self.item = item; self.from = from }
    }

    /// A code round is done (`resultReady`) before its tests and review have run: the message waits for the review of
    /// this round, else it would carry the previous round's (owner 09/12/2026, #31: «Vòng 2 xong» with round 1's points).
    public enum RoundDone: Equatable, Sendable {
        case wait
        /// The review of this round is in: send it.
        case withReview
        /// Nothing more is coming (review skipped, refused or waiting for the owner on the Mac), or it took too long.
        case withoutReview
        /// The ticket moved on: its own message will say so.
        case drop
    }

    /// Between the end of the code and the start of the tests nothing looks busy yet: wait this long at least.
    public static let reviewGrace: TimeInterval = 30
    public static let reviewMaxWait: TimeInterval = 45 * 60

    public static func roundDone(item: ImprovementItem, reviews: [ReviewRecord], pipelineBusy: Bool, waited: TimeInterval) -> RoundDone {
        guard item.state == .resultReady else { return .drop }
        if reviews.contains(where: { $0.subRound == item.subRound }) { return .withReview }
        if waited >= reviewMaxWait { return .withoutReview }
        if pipelineBusy || waited < reviewGrace { return .wait }
        return .withoutReview
    }

    public static let notified: Set<ItemState> = [.planReady, .resultReady, .failed, .pausedLimit, .merged]

    /// Only tickets seen before: the first reading after launch sends nothing.
    public static func changes(previous: [Int64: ItemState], items: [ImprovementItem]) -> [Event] {
        items.compactMap { item in
            guard let old = previous[item.id], old != item.state, notified.contains(item.state) else { return nil }
            return Event(item: item, from: old)
        }
    }

    public static func snapshot(_ items: [ImprovementItem]) -> [Int64: ItemState] {
        Dictionary(items.map { ($0.id, $0.state) }, uniquingKeysWith: { _, b in b })
    }
}

public enum TelegramText {
    /// «53 files changed, 8975 insertions(+), 245 deletions(-)» → «53 file +8975/−245» (nil when git said nothing usable).
    public static func diffShort(_ diffStat: String) -> String? {
        guard let line = diffStat.components(separatedBy: "\n").last(where: { $0.contains("changed") }) else { return nil }
        func number(before word: String) -> Int {
            guard let r = line.range(of: word) else { return 0 }
            return Int(line[..<r.lowerBound].split(whereSeparator: { !$0.isNumber }).last ?? "") ?? 0
        }
        let files = number(before: " file")
        guard files > 0 else { return nil }
        return "\(files) file +\(number(before: " insertion"))/−\(number(before: " deletion"))"
    }

    /// The short note when a code round ends, before its tests and review: no buttons, the review message follows.
    /// `next`: what runs now («test rồi review bằng gpt-6.2-sol»), or why nothing will («chưa review: …»).
    public static func codeDone(title: String, round: String, coder: String, minutes: Int?, diffStat: String?, cost: Double?, next: String) -> String {
        var facts: [String] = []
        if let minutes { facts.append(minutes < 1 ? "dưới 1 phút" : "\(minutes) phút") }
        if let d = diffStat.flatMap(diffShort) { facts.append("nhánh: " + d) }
        if let cost, cost > 0 { facts.append(cost.usdText) }
        var out = "⚙️ \(title)\n\(html(coder)) code xong \(round.lowercased())"
        if !facts.isEmpty { out += " (" + facts.joined(separator: " · ") + ")" }
        return out + "\n" + html(next)
    }
    /// For `parse_mode: HTML`.
    public static func html(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    /// Telegram refuses messages above 4096 characters: keep the end of long text (a log's newest lines).
    public static func tail(_ s: String, max: Int = 3500) -> String {
        s.count <= max ? s : "…" + String(s.suffix(max))
    }

    /// «claude-opus-5-5» → «opus-5-5»: a button has little room; other names stay.
    public static func shortModel(_ model: String) -> String {
        model.hasPrefix("claude-") ? String(model.dropFirst("claude-".count)) : model
    }

    public static func head(_ s: String, max: Int = 1200) -> String {
        s.count <= max ? s : String(s.prefix(max)) + "…"
    }

    /// AI text (plan, review) for a phone: `code` and file:line become <code> (Telegram would make `mod.rs` a link),
    /// **bold** stays bold, «- » items become «• », items marked fixed / partly fixed / not fixed get ✅ 🟡 🔴,
    /// and an all-caps heading line is bold.
    public static func readable(_ text: String, max: Int = 3600) -> String {
        let lines = head(text, max: max).components(separatedBy: "\n").map { raw -> String in
            var line = raw
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") { line = "• " + trimmed.dropFirst(2) }
            let low = line.lowercased()
            if line.hasPrefix("• ") {
                if low.contains("chưa sửa") { line = "🔴 " + line.dropFirst(2) }
                else if low.contains("sửa một phần") { line = "🟡 " + line.dropFirst(2) }
                else if low.contains("đã sửa") { line = "✅ " + line.dropFirst(2) }
            }
            var h = html(line)
            h = h.replacingOccurrences(of: #"`([^`\n]+)`"#, with: "<code>$1</code>", options: .regularExpression)
            h = h.replacingOccurrences(of: #"\*\*([^*\n]+)\*\*"#, with: "<b>$1</b>", options: .regularExpression)
            let letters = trimmed.filter(\.isLetter)
            if !letters.isEmpty, letters == letters.uppercased(), trimmed.count < 60, !trimmed.hasPrefix("- ") { h = "<b>\(h)</b>" }
            return h
        }
        return lines.joined(separator: "\n")
    }

    /// A review's verdict in words.
    public static func verdict(_ v: String) -> String {
        switch v.lowercased() {
        case "accept": return "✅ đạt"
        case "revise": return "🟡 cần sửa tiếp"
        case "reject": return "🔴 không đạt"
        default: return "❔ chưa rõ"
        }
    }

    /// How a review judged the points of the round before: «- 14#1: đã sửa — …» lines.
    public static func tally(_ review: String) -> (fixed: Int, partial: Int, notFixed: Int) {
        var t = (fixed: 0, partial: 0, notFixed: 0)
        for line in review.lowercased().components(separatedBy: "\n") {
            let l = line.trimmingCharacters(in: .whitespaces)
            guard l.hasPrefix("-") || l.hasPrefix("*") || l.hasPrefix("•") else { continue }
            if l.contains("chưa sửa") { t.notFixed += 1 }
            else if l.contains("sửa một phần") { t.partial += 1 }
            else if l.contains("đã sửa") { t.fixed += 1 }
        }
        return t
    }
}

/// `~/.soul-lab/logs/telegram.log`: every command and button from Telegram, and every message from strangers.
public enum TelegramAudit {
    private static let lock = NSLock()

    public static func logURL(_ paths: LabPaths) -> URL { paths.logsDir.appendingPathComponent("telegram.log") }

    public static func append(_ text: String, paths: LabPaths, date: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let url = logURL(paths)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let h = try? FileHandle(forWritingTo: url) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: Data((f.string(from: date) + "\t" + text.replacingOccurrences(of: "\n", with: " ⏎ ") + "\n").utf8))
    }
}

public enum TelegramError: Error, LocalizedError {
    case api(String)
    public var errorDescription: String? {
        switch self { case .api(let m): return "Telegram: \(m)" }
    }
}

/// The Bot API over HTTPS. The token is part of every URL, so URLs are never logged or shown.
public struct TelegramAPI: Sendable {
    let token: String
    let session: URLSession

    public init(token: String, session: URLSession = .shared) {
        self.token = token
        self.session = session
    }

    @discardableResult
    public func call(_ method: String, _ params: [String: Any], timeout: TimeInterval = 20) async throws -> Any {
        guard let url = URL(string: "https://api.telegram.org/bot\(token)/\(method)") else { throw TelegramError.api("token không hợp lệ") }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: params)
        let (data, _) = try await session.data(for: req)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw TelegramError.api("trả lời không đọc được") }
        guard obj["ok"] as? Bool == true else { throw TelegramError.api(obj["description"] as? String ?? "lỗi không rõ") }
        return obj["result"] ?? NSNull()
    }

    /// Long polling: waits up to `wait` seconds for new updates.
    public func updates(offset: Int64, wait: Int = 50) async throws -> [TelegramUpdate] {
        let result = try await call("getUpdates", ["offset": offset, "timeout": wait, "allowed_updates": ["message", "callback_query"]],
                                    timeout: TimeInterval(wait + 15))
        return ((result as? [[String: Any]]) ?? []).compactMap(TelegramUpdate.parse)
    }

    /// Buttons: rows of (title, action).
    @discardableResult
    public func send(chatId: Int64, html: String, buttons: [[(String, TelegramAction)]] = [], replyTo: Int64? = nil) async throws -> Int64 {
        var p: [String: Any] = ["chat_id": chatId, "text": html, "parse_mode": "HTML", "disable_web_page_preview": true]
        if !buttons.isEmpty { p["reply_markup"] = Self.keyboard(buttons) }
        if let replyTo { p["reply_parameters"] = ["message_id": replyTo, "allow_sending_without_reply": true] }
        let r = try await call("sendMessage", p)
        return TelegramUpdate.int64((r as? [String: Any])?["message_id"]) ?? 0
    }

    public func edit(chatId: Int64, messageId: Int64, html: String, buttons: [[(String, TelegramAction)]] = []) async throws {
        var p: [String: Any] = ["chat_id": chatId, "message_id": messageId, "text": html, "parse_mode": "HTML", "disable_web_page_preview": true]
        p["reply_markup"] = Self.keyboard(buttons)
        try await call("editMessageText", p)
    }

    public func answerButton(_ queryId: String, text: String = "") async {
        _ = try? await call("answerCallbackQuery", ["callback_query_id": queryId, "text": text])
    }

    /// The account the token belongs to (`getMe`): the Settings check.
    public func botName() async throws -> String {
        let r = try await call("getMe", [:])
        return ((r as? [String: Any])?["username"] as? String).map { "@" + $0 } ?? "?"
    }

    /// Puts the lab's keys under the message box (they stay there).
    public func sendKeys(chatId: Int64, html: String) async throws {
        let keys = TelegramCommand.keys.map { row in row.map { ["text": $0] } }
        try await call("sendMessage", ["chat_id": chatId, "text": html, "parse_mode": "HTML", "disable_web_page_preview": true,
                                       "reply_markup": ["keyboard": keys, "resize_keyboard": true, "is_persistent": true]])
    }

    static func keyboard(_ rows: [[(String, TelegramAction)]]) -> [String: Any] {
        ["inline_keyboard": rows.map { row in row.map { ["text": $0.0, "callback_data": $0.1.data] } }]
    }
}

/// How tickets are shown in the bot's menu.
public enum TelegramMenu {
    public static func mark(_ state: ItemState) -> String {
        switch state {
        case .planReady, .resultReady: return "🟡"
        case .planning, .working, .measuring: return "⚙️"
        case .failed, .pausedLimit: return "🔴"
        case .planApproved: return "🔵"
        case .draft: return "⚪️"
        case .merged: return "✅"
        case .discarded, .cancelled: return "⚫️"
        }
    }

    /// Order in a project: waiting for the owner, running, broken, approved, drafts; finished tickets are only counted.
    static func rank(_ s: ItemState) -> Int {
        switch s {
        case .planReady, .resultReady: return 0
        case .planning, .working, .measuring: return 1
        case .failed, .pausedLimit: return 2
        case .planApproved: return 3
        case .draft: return 4
        default: return 5
        }
    }

    public static func openTickets(_ items: [ImprovementItem]) -> [ImprovementItem] {
        items.filter { !$0.state.isTerminal }.sorted { (rank($0.state), -$0.id) < (rank($1.state), -$1.id) }
    }

    /// What a ticket waits for, in two or three words.
    public static func need(_ state: ItemState) -> String {
        switch state {
        case .planReady: return "duyệt kế hoạch"
        case .resultReady: return "duyệt kết quả"
        case .failed: return "bị lỗi"
        case .pausedLimit: return "chạm hạn mức"
        case .planApproved: return "chờ ra lệnh code"
        case .draft: return "nháp, chưa có kế hoạch"
        default: return state.label.lowercased()
        }
    }

    /// The owner's quick moves for a ticket in this state; laptop-only work is left out. `reviewAccepted`: the review of the
    /// current round lets the owner merge (`OwnerMergeReview.allowed`: accepted, or every point skipped).
    /// `coder`: the model the code buttons will use, shown on them («🔁 Vòng sau · opus-5-5»). `points`: the review's points
    /// (open, set aside) behind «📋 Các ý».
    public static func actions(for id: Int64, state: ItemState, reviewAccepted: Bool, resultOffered: Bool,
                               coder: String? = nil, points: Int = 0) -> [[(String, TelegramAction)]] {
        let by = coder.map { " · " + TelegramText.shortModel($0) } ?? ""
        switch state {
        case .draft: return [[("🧠 Lập kế hoạch", .planPrepare(id))]]
        case .planReady: return [[("✅ Duyệt & code" + by, .approvePlanAndCode(id))], [("🧠 Lập lại theo ý sếp", .planPrepare(id))]]
        case .planApproved: return [[("▶️ Code vòng 1" + by, .codeContinue(id))]]
        case .resultReady:
            var rows: [[(String, TelegramAction)]] = [[("🔁 Làm vòng sau" + by, .nextRound(id))]]
            if reviewAccepted, resultOffered { rows[0].append(("🔀 Merge…", .mergeAsk(id))) }
            if points > 0 { rows.append([("📋 Các ý (\(points)) · bác/giữ", .points(id))]) }
            return rows
        case .failed: return [[("🔁 Code tiếp" + by, .codeContinue(id))], [("🧠 Lập lại kế hoạch", .planPrepare(id))]]
        default: return []
        }
    }

    /// A button title: `🟡 #30 Mốc 1 · Khung app…`.
    public static func ticketTitle(_ i: ImprovementItem, max: Int = 44) -> String {
        let t = i.title.count > max ? String(i.title.prefix(max)) + "…" : i.title
        return "\(mark(i.state)) #\(i.id) \(t)"
    }

    /// Callback data is at most 64 bytes: a project id that does not fit cannot be a button.
    public static func fitsButton(projectId: String) -> Bool {
        TelegramAction.project(projectId).data.utf8.count <= 64 && !projectId.contains(":")
    }
}

/// The review of a ticket the way the «SẾP CẦN QUYẾT» box shows it: one line per round, then the points still open with
/// their weight and gist. The full text stays behind a button.
public enum ReviewDigest {
    public static func severity(_ s: ReviewFinding.Severity) -> String {
        switch s {
        case .major: return "🔴 <b>NẶNG</b>"
        case .medium: return "🟠 <b>VỪA</b>"
        case .minor: return "⚪️ <b>NHẸ</b>"
        case .unknown: return "❔"
        }
    }

    /// «nối tiếp ý 4 vòng 2», or «ý mới».
    static func origin(_ f: ReviewFinding, reviews: [ReviewRecord]) -> String {
        guard !f.continues.isEmpty else { return "ý mới" }
        let parts = f.continues.split(separator: "#")
        guard parts.count == 2, let rid = Int64(parts[0]) else { return "nối tiếp ý cũ" }
        let sub = reviews.first { $0.id == rid }?.subRound
        return "nối tiếp ý \(parts[1])" + (sub.map { " vòng \($0 + 1)" } ?? "")
    }

    /// The gist of a point: its «Ý CHÍNH», else the first sentence of its text.
    static func gist(_ f: ReviewFinding, max: Int = 160) -> String {
        let g = f.gist.trimmingCharacters(in: .whitespacesAndNewlines)
        if !g.isEmpty { return TelegramText.head(g, max: max) }
        let t = f.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let first = t.split(whereSeparator: { $0 == "\n" }).first.map(String.init) ?? t
        return TelegramText.head(first, max: max)
    }

    /// «📋 Các ý»: every point of the current review with its number, what the owner decided, and how to decide from the phone.
    public static func points(itemId: Int64, review: ReviewRecord, reviews: [ReviewRecord], findings: [ReviewFinding]) -> String {
        let mine = findings.filter { $0.reviewId == review.id }.sorted { $0.index < $1.index }
        let open = mine.filter { $0.disposition == .open }.count
        let aside = mine.filter { $0.disposition == .rejected }.count
        var lines = ["📋 <b>#\(itemId) · ý review vòng \(review.subRound + 1)</b> · \(TelegramText.html(review.model))",
                     "\(open) cần sửa" + (aside > 0 ? " · \(aside) sếp bác" : "") + (mine.count - open - aside > 0 ? " · \(mine.count - open - aside) đã sửa" : "")]
        for f in mine {
            var line = "\n<b>\(f.index).</b> \(severity(f.severity)) \(TelegramText.readable(gist(f, max: 220)))"
            if !f.location.isEmpty { line += "\n    <code>\(TelegramText.html(TelegramText.head(f.location, max: 80)))</code>" }
            var notes: [String] = []
            if !f.continues.isEmpty { notes.append(origin(f, reviews: reviews)) }
            if f.skippable { notes.append("review: có thể bỏ qua") }
            if f.outOfScope { notes.append("ngoài phạm vi") }
            switch f.disposition {
            case .open: break
            case .fixed: notes.append("☑️ đã sửa")
            case .rejected: notes.append("✋ sếp bác" + (f.reason.isEmpty ? "" : ": " + TelegramText.html(TelegramText.head(f.reason, max: 120))))
            }
            if !notes.isEmpty { line += "\n    <i>↳ \(notes.joined(separator: " · "))</i>" }
            lines.append(line)
        }
        lines.append("\n<i>✋ bác: vòng sau không sửa ý đó. Bác hết thì Merge được. Reply tin này «3 5 lý do» để bác kèm lý do, «giữ 3» để giữ lại.</i>")
        return lines.joined(separator: "\n")
    }

    public static func render(reviews: [ReviewRecord], findings: [ReviewFinding], maxPoints: Int = 6) -> String {
        // The last review of each round.
        var lastBySub: [Int: ReviewRecord] = [:]
        for r in reviews { if (lastBySub[r.subRound]?.id ?? .min) < r.id { lastBySub[r.subRound] = r } }
        let rounds = lastBySub.keys.sorted().compactMap { lastBySub[$0] }
        guard let current = rounds.last else { return "Chưa có review." }

        var lines: [String] = []
        var previousCount: Int?
        for r in rounds {
            let mine = findings.filter { $0.reviewId == r.id }
            var line = "<b>Vòng \(r.subRound + 1)</b> → "
            line += r.verdict == "accept" ? "✅ review ưng" : "🟡 chưa ưng"
            if !mine.isEmpty { line += " · \(mine.count) ý" }
            let t = TelegramText.tally(r.text)
            if let prev = previousCount, prev > 0, t.fixed + t.partial + t.notFixed > 0 {
                line += " · sửa \(t.fixed)/\(prev)" + (t.partial > 0 ? " (\(t.partial) một phần)" : "")
            }
            lines.append(line)
            previousCount = mine.count
        }

        let open = findings.filter { $0.reviewId == current.id && $0.disposition == .open }.sorted { $0.index < $1.index }
        if current.verdict == "accept" {
            lines.append("\n✅ Người review (\(TelegramText.html(current.model))) đã ưng bản hiện tại.")
        } else if OwnerMergeReview.evaluate(review: current, findings: findings) == .ownerDecidedAll {
            lines.append("\n✅ Sếp đã bỏ qua mọi ý của người review: Merge được bản này.")
        } else if !open.isEmpty {
            lines.append("\n<b>\(open.count) ý cần sửa</b> · \(TelegramText.html(current.model))")
        }
        for f in open.prefix(maxPoints) {
            lines.append("\n\(severity(f.severity)) \(TelegramText.readable(gist(f)))")
            let chain = RoundHistory.chainLength(f, all: findings)
            let long = chain >= RoundHistory.chainWarnAt ? " · ⚠️ \(chain) vòng liền, cân nhắc bỏ qua" : ""
            lines.append("    <i>↳ \(origin(f, reviews: reviews))\(long)\(f.skippable ? " · có thể bỏ qua" : "")\(f.outOfScope ? " · ngoài phạm vi" : "")</i>")
        }
        if open.count > maxPoints { lines.append("\n… và \(open.count - maxPoints) ý khác") }
        if current.verdict != "accept", !open.isEmpty {
            lines.append("\n<i>Duyệt thì vòng \(current.subRound + 2) sửa theo các ý này rồi review lại.</i>")
        }
        return lines.joined(separator: "\n")
    }
}
