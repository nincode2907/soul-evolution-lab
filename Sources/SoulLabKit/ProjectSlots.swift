import Foundation

/// A project's own panel on a lab screen, written as data: the lab adapts to each project without a new build.
public struct ProjectSlot: Codable, Equatable, Sendable, Identifiable {
    public enum Place: String, Codable, CaseIterable, Sendable {
        case overview, operate
        public var label: String { self == .overview ? "Tổng quan" : "Vận hành" }
    }
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case command, metric, file, link, button
        public var label: String {
            switch self {
            case .command: return "Kết quả lệnh"
            case .metric: return "Con số"
            case .file: return "Nội dung file"
            case .link: return "Đường link"
            case .button: return "Nút chạy lệnh"
            }
        }
        public var icon: String {
            switch self {
            case .command: return "terminal"
            case .metric: return "number"
            case .file: return "doc.text"
            case .link: return "link"
            case .button: return "play.circle"
            }
        }
    }

    public var id: String
    public var place: Place
    public var kind: Kind
    public var title: String
    public var value: String
    public var pattern: String
    public var unit: String
    public var note: String

    public init(id: String, place: Place = .overview, kind: Kind, title: String, value: String, pattern: String = "", unit: String = "", note: String = "") {
        self.id = id; self.place = place; self.kind = kind; self.title = title; self.value = value
        self.pattern = pattern; self.unit = unit; self.note = note
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        place = (try? c.decode(Place.self, forKey: .place)) ?? .overview
        kind = try c.decode(Kind.self, forKey: .kind)
        title = try c.decode(String.self, forKey: .title)
        value = try c.decode(String.self, forKey: .value)
        pattern = (try? c.decode(String.self, forKey: .pattern)) ?? ""
        unit = (try? c.decode(String.self, forKey: .unit)) ?? ""
        note = (try? c.decode(String.self, forKey: .note)) ?? ""
    }
}

/// What a panel shows after it ran.
public struct SlotValue: Equatable, Sendable {
    public var text: String
    public var ok: Bool
    public var at: Date
    public init(text: String, ok: Bool, at: Date = Date()) { self.text = text; self.ok = ok; self.at = at }
}

public enum ProjectSlots {
    static let key = "slots"

    public static func load(db: LabDatabase, projectId: String) -> [ProjectSlot] {
        db.getSetting(projectId: projectId, key: key).flatMap { try? JSONDecoder().decode([ProjectSlot].self, from: Data($0.utf8)) } ?? []
    }

    public static func rawJSON(db: LabDatabase, projectId: String) -> String {
        db.getSetting(projectId: projectId, key: key) ?? "[]"
    }

    public static func save(_ slots: [ProjectSlot], db: LabDatabase, projectId: String) throws {
        let data = try JSONEncoder.pretty.encode(slots)
        try db.setSetting(projectId: projectId, key: key, value: String(decoding: data, as: UTF8.self))
    }

    /// Reasons a list of panels cannot be saved. Empty = fine.
    public static func problems(_ slots: [ProjectSlot]) -> [String] {
        var out: [String] = []
        var ids = Set<String>()
        for s in slots {
            let name = s.title.isEmpty ? s.id : s.title
            if s.id.isEmpty || s.id.range(of: #"^[a-z0-9][a-z0-9-]{0,40}$"#, options: .regularExpression) == nil {
                out.append("«\(name)»: id chỉ gồm chữ thường, số và gạch nối.")
            }
            if ids.contains(s.id) { out.append("Trùng id «\(s.id)».") }
            ids.insert(s.id)
            if s.title.trimmingCharacters(in: .whitespaces).isEmpty { out.append("Ô «\(s.id)» chưa có tên.") }
            let v = s.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if v.isEmpty { out.append("«\(name)» chưa có nội dung.") }
            if v.count > 600 { out.append("«\(name)»: lệnh dài quá 600 ký tự.") }
            switch s.kind {
            case .link:
                if !(v.hasPrefix("http://") || v.hasPrefix("https://")) { out.append("«\(name)»: link phải bắt đầu bằng http(s)://.") }
            case .file:
                if v.hasPrefix("/") || v.split(separator: "/").contains("..") { out.append("«\(name)»: file phải nằm trong repo (đường dẫn tương đối, không có ..).") }
            case .metric:
                if !s.pattern.isEmpty, (try? NSRegularExpression(pattern: s.pattern)) == nil { out.append("«\(name)»: regex không hợp lệ.") }
            case .command, .button:
                break
            }
        }
        return out
    }

    /// The JSON array inside a model answer (a ```json block, or the first `[` … last `]`).
    public static func parseAnswer(_ text: String) -> [ProjectSlot]? {
        var body = text
        if let open = text.range(of: "```json") {
            let rest = text[open.upperBound...]
            if let close = rest.range(of: "```") { body = String(rest[..<close.lowerBound]) }
        } else if let a = text.firstIndex(of: "["), let b = text.lastIndex(of: "]"), a < b {
            body = String(text[a...b])
        }
        return try? JSONDecoder().decode([ProjectSlot].self, from: Data(body.utf8))
    }

    /// Reads a panel. Commands run in the repo with the lab's clean environment and a short time limit.
    public static func evaluate(_ slot: ProjectSlot, repoPath: String) -> SlotValue {
        switch slot.kind {
        case .link:
            return SlotValue(text: slot.value, ok: true)
        case .button:
            return SlotValue(text: "", ok: true)
        case .file:
            let path = (repoPath as NSString).appendingPathComponent(slot.value)
            guard problems([slot]).isEmpty, let text = try? String(contentsOfFile: path, encoding: .utf8) else {
                return SlotValue(text: "Không đọc được \(slot.value)", ok: false)
            }
            return SlotValue(text: String(text.suffix(2400)), ok: true)
        case .command, .metric:
            let out = ProjectOps.run(slot.value, repoPath: repoPath, timeoutSeconds: 20)
            let raw = (out.stdout + (out.stderr.isEmpty ? "" : "\n" + out.stderr)).trimmingCharacters(in: .whitespacesAndNewlines)
            if slot.kind == .metric {
                guard out.exitCode == 0, let n = metric(raw, pattern: slot.pattern) else {
                    return SlotValue(text: out.exitCode == 0 ? "Không thấy số" : "exit \(out.exitCode)", ok: false)
                }
                return SlotValue(text: slot.unit.isEmpty ? n : "\(n) \(slot.unit)", ok: true)
            }
            return SlotValue(text: String(raw.suffix(2400)), ok: out.exitCode == 0)
        }
    }

    /// First number of the text, or group 1 of `pattern`.
    public static func metric(_ text: String, pattern: String) -> String? {
        let re = try? NSRegularExpression(pattern: pattern.isEmpty ? #"(-?[0-9]+(?:[.,][0-9]+)?)"# : pattern)
        let ns = text as NSString
        guard let m = re?.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let r = m.numberOfRanges > 1 && m.range(at: 1).location != NSNotFound ? m.range(at: 1) : m.range
        return ns.substring(with: r)
    }

    /// Top level of the repo for the model: names only.
    public static func repoListing(_ repoPath: String) -> String {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: repoPath))?.filter { !$0.hasPrefix(".") || $0 == ".env.example" }.sorted() ?? []
        return names.prefix(80).joined(separator: ", ")
    }
}
