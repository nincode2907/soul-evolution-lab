import Foundation

/// One service of a project in the Dev Hub registry (`dev-hub/projects.yml`).
public struct DevHubService: Equatable, Sendable, Identifiable {
    public var name: String
    public var type: String
    public var localPort: Int?
    public var hostname: String?
    public var container: String?
    public var proxyEnabled: Bool
    public var id: String { name }

    public init(name: String, type: String = "web", localPort: Int? = nil, hostname: String? = nil, container: String? = nil, proxyEnabled: Bool = false) {
        self.name = name; self.type = type; self.localPort = localPort; self.hostname = hostname; self.container = container; self.proxyEnabled = proxyEnabled
    }
}

public struct DevHubProject: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var path: String
    public var portBlock: ClosedRange<Int>?
    public var notes: String
    public var services: [DevHubService]

    /// The port a browser opens: the first web service, else the first service with a port.
    public var webPort: Int? {
        (services.first { $0.type == "web" && $0.localPort != nil } ?? services.first { $0.localPort != nil })?.localPort
    }
}

/// The owner's Dev Hub keeps the one list of local projects, their port blocks and hostnames. The lab reads it (owner 03/12/2026)
/// instead of keeping a second list, and reserves a block there when a project is born.
public struct DevHubRegistry: Equatable, Sendable {
    public static let defaultPath = NSHomeDirectory() + "/Desktop/workspace/personal/dev-hub/projects.yml"

    public let path: String
    public let projects: [DevHubProject]

    public static func load(path: String = defaultPath) -> DevHubRegistry? {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        return DevHubRegistry(path: path, projects: parse(text))
    }

    /// The registry is plain two-level YAML (projects, each with services); this reads exactly that shape.
    public static func parse(_ text: String) -> [DevHubProject] {
        var out: [DevHubProject] = []
        var inProjects = false
        var listKey = ""          // the project key whose list items follow: "services" or "port_block"
        var blockNumbers: [Int] = []

        func value(_ s: Substring) -> String {
            var v = s.trimmingCharacters(in: .whitespaces)
            if v.count >= 2, (v.hasPrefix("\"") && v.hasSuffix("\"")) || (v.hasPrefix("'") && v.hasSuffix("'")) { v = String(v.dropFirst().dropLast()) }
            return v == "null" || v == "~" ? "" : v
        }
        func split(_ s: String) -> (key: String, value: String)? {
            guard let colon = s.firstIndex(of: ":") else { return nil }
            return (String(s[..<colon]).trimmingCharacters(in: .whitespaces), value(s[s.index(after: colon)...]))
        }
        func closeBlock() {
            if blockNumbers.count >= 2, !out.isEmpty { out[out.count - 1].portBlock = blockNumbers[0]...max(blockNumbers[0], blockNumbers[1]) }
            blockNumbers = []
        }
        func setProject(_ key: String, _ v: String) {
            guard !out.isEmpty else { return }
            let i = out.count - 1
            switch key {
            case "name": out[i].name = v
            case "id": out[i].id = v
            case "path": out[i].path = v
            case "notes": out[i].notes = v
            case "port_block":
                let nums = v.trimmingCharacters(in: CharacterSet(charactersIn: "[] ")).split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                if nums.count >= 2 { out[i].portBlock = nums[0]...max(nums[0], nums[1]) }
                listKey = v.isEmpty ? "port_block" : ""
            case "services": listKey = "services"
            default: break
            }
        }
        func setService(_ key: String, _ v: String) {
            guard !out.isEmpty, !out[out.count - 1].services.isEmpty else { return }
            let i = out.count - 1, j = out[i].services.count - 1
            switch key {
            case "name": out[i].services[j].name = v
            case "type": out[i].services[j].type = v
            case "local_port": out[i].services[j].localPort = Int(v)
            case "hostname": out[i].services[j].hostname = v.isEmpty ? nil : v
            case "container": out[i].services[j].container = v.isEmpty ? nil : v
            case "proxy_enabled": out[i].services[j].proxyEnabled = v == "true"
            default: break
            }
        }

        for raw in text.components(separatedBy: "\n") {
            let line = raw.replacingOccurrences(of: "\t", with: "    ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let indent = line.prefix { $0 == " " }.count
            if indent == 0 {
                closeBlock()
                inProjects = trimmed.hasPrefix("projects:")
                continue
            }
            guard inProjects else { continue }
            if indent == 2, trimmed.hasPrefix("- ") {
                closeBlock()
                listKey = ""
                out.append(DevHubProject(id: "", name: "", path: "", portBlock: nil, notes: "", services: []))
                if let kv = split(String(trimmed.dropFirst(2))) { setProject(kv.key, kv.value) }
            } else if indent == 4, !trimmed.hasPrefix("- ") {
                closeBlock()
                listKey = ""
                if let kv = split(trimmed) { setProject(kv.key, kv.value) }
            } else if indent >= 6, trimmed.hasPrefix("- ") {
                let rest = String(trimmed.dropFirst(2))
                if listKey == "port_block" {
                    if let n = Int(rest.trimmingCharacters(in: .whitespaces)) { blockNumbers.append(n) }
                } else if listKey == "services", !out.isEmpty {
                    out[out.count - 1].services.append(DevHubService(name: ""))
                    if let kv = split(rest) { setService(kv.key, kv.value) }
                }
            } else if indent >= 8, listKey == "services" {
                if let kv = split(trimmed) { setService(kv.key, kv.value) }
            }
        }
        closeBlock()
        return out.filter { !$0.path.isEmpty }
    }

    /// The entry of a repo: its own path, or a registered path inside it (a tool in a subfolder).
    public func project(forRepo repoPath: String) -> DevHubProject? {
        let repo = (repoPath as NSString).standardizingPath
        return projects.first { ($0.path as NSString).standardizingPath == repo }
            ?? projects.first { ($0.path as NSString).standardizingPath.hasPrefix(repo + "/") }
    }

    /// Dev Hub's own rule (`src/discovery.ts`): the first 100-port block from 15000 that no project holds and where nothing listens.
    public func nextFreeBlock(isListening: (Int) -> Bool = PortProbe.isListening) -> ClosedRange<Int>? {
        var n = 15000
        while n + 99 <= 65535 {
            let block = n...(n + 99)
            if !projects.contains(where: { $0.portBlock.map { $0.overlaps(block) } ?? false }), !block.contains(where: isListening) { return block }
            n += 100
        }
        return nil
    }

    /// The entry text in the registry's own style (inline block, one web service on the first port).
    public static func entryYAML(name: String, id: String, path: String, block: ClosedRange<Int>, notes: String, services: [DevHubService]) -> String {
        var lines = [
            "  - name: \(name)",
            "    id: \(id)",
            "    path: \(path)",
            "    port_block: [\(block.lowerBound), \(block.upperBound)]",
        ]
        if !notes.isEmpty { lines.append("    notes: \(notes.replacingOccurrences(of: "\n", with: " "))") }
        lines.append("    services:")
        for s in services {
            lines.append("      - name: \(s.name)")
            lines.append("        type: \(s.type)")
            if let p = s.localPort {
                lines.append("        local_port: \(p)")
                lines.append("        internal_port: \(p)")
                lines.append("        target_port: \(p)")
            }
            if let h = s.hostname { lines.append("        hostname: \(h)") }
            lines.append("        container: \(s.container ?? "null")")
            lines.append("        proxy_enabled: \(s.proxyEnabled)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Adds a project at the end of the registry. Refuses a path or id that is already there, or a block that overlaps one.
    @discardableResult
    public func reserve(name: String, id: String, path: String, block: ClosedRange<Int>, notes: String = "", services: [DevHubService]) throws -> DevHubRegistry {
        if projects.contains(where: { $0.path == path || $0.id == id }) { throw DevHubError.alreadyRegistered(id) }
        if let clash = projects.first(where: { $0.portBlock.map { $0.overlaps(block) } ?? false }) { throw DevHubError.blockTaken(clash.name) }
        var text = try String(contentsOfFile: self.path, encoding: .utf8)
        guard DevHubRegistry.parse(text).count == projects.count else { throw DevHubError.changedOnDisk }
        if !text.hasSuffix("\n") { text += "\n" }
        text += DevHubRegistry.entryYAML(name: name, id: id, path: path, block: block, notes: notes, services: services)
        let after = DevHubRegistry.parse(text)
        guard after.count == projects.count + 1, after.last?.path == path else { throw DevHubError.notAppendable }
        try text.write(toFile: self.path, atomically: true, encoding: .utf8)
        return DevHubRegistry(path: self.path, projects: after)
    }
}

public enum DevHubError: Error, LocalizedError, Equatable {
    case alreadyRegistered(String), blockTaken(String), changedOnDisk, notAppendable

    public var errorDescription: String? {
        switch self {
        case .alreadyRegistered(let id): return "Dev Hub đã có project «\(id)»: dùng lại khối cổng đã cấp, không cấp khối khác."
        case .blockTaken(let name): return "Khối cổng này đã thuộc về «\(name)» trong Dev Hub."
        case .changedOnDisk: return "projects.yml của Dev Hub vừa đổi trên đĩa: đọc lại rồi thử lại."
        case .notAppendable: return "Không thêm được vào projects.yml (danh sách projects không nằm cuối tệp). Thêm tay rồi bấm chạy tiếp."
        }
    }
}

public enum PortProbe {
    /// True when something accepts TCP connections on 127.0.0.1:port.
    public static func isListening(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var tv = timeval(tv_sec: 0, tv_usec: 300_000)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(clamping: port)).bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
        }
    }
}
