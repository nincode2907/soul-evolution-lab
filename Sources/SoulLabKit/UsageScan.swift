import Foundation

// MARK: - «Quét dữ liệu sử dụng»: the owner's real chat with Soul over a period, read through the read-only account

/// One real turn: what the owner wrote and what Soul answered, with what went wrong around it.
public struct UsageTurn: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let createdAt: Date?
    public let input: String
    public let output: String
    public let status: String
    public let error: String
    public let model: String
    public let elapsedMs: Int
    public var conversationId: Int64 = 0
    public var tools: [String] = []
    public var toolErrors: Int = 0
    public var memoryProposed = false
    public var memoryRejected = false
    public var memoryReason = ""

    public static let slowMs = 30_000

    public var failed: Bool { status != "completed" || !error.isEmpty }
    public var slow: Bool { elapsedMs >= Self.slowMs }
    public var hasIssue: Bool { failed || slow || toolErrors > 0 || memoryRejected }

    /// Short Vietnamese labels of what went wrong, for the list and the digest.
    public var issueLabels: [String] {
        var out: [String] = []
        if failed { out.append(error.isEmpty ? "lỗi (\(status))" : "lỗi: \(error)") }
        if slow { out.append("chậm \(elapsedMs / 1000)s") }
        if toolErrors > 0 { out.append("\(toolErrors) công cụ lỗi") }
        if memoryRejected { out.append("ký ức bị từ chối\(memoryReason.isEmpty ? "" : ": \(memoryReason)")") }
        return out
    }
}

public struct UsageScan: Equatable, Sendable {
    public let from: Date
    public let to: Date
    public let turns: [UsageTurn]
    public let toolCounts: [String: Int]

    public var issues: [UsageTurn] { turns.filter(\.hasIssue) }
    public var failedCount: Int { turns.filter(\.failed).count }
    public var slowCount: Int { turns.filter(\.slow).count }
    public var memoryRejectedCount: Int { turns.filter(\.memoryRejected).count }
    public var memoryProposedCount: Int { turns.filter(\.memoryProposed).count }
    public var successRate: Double { turns.isEmpty ? 0 : Double(turns.count - failedCount) / Double(turns.count) * 100 }
    public var p50Ms: Int { SoulMySQLClient.percentile(turns.map(\.elapsedMs).sorted(), 0.5) }
    public var p95Ms: Int { SoulMySQLClient.percentile(turns.map(\.elapsedMs).sorted(), 0.95) }

    /// What is sent to the reviewing model: every turn the owner kept (not `excluded`), in the order they happened, with its
    /// flags; every text through `SecretMasker`, cut at `maxChars`. The owner sees exactly this text before anything is sent.
    public func digest(excluding excluded: Set<Int64> = [], maxChars: Int = 80_000, perText: Int = 900) -> String {
        let kept = turns.filter { !excluded.contains($0.id) }
        let f = DateFormatter()
        f.dateFormat = "dd/MM HH:mm"
        var out = """
        # Dữ liệu dùng thật của Soul (\(f.string(from: from)) → \(f.string(from: to)))

        - Lượt chat gửi kèm: \(kept.count)\(excluded.isEmpty ? "" : " (sếp đã loại \(turns.count - kept.count) lượt)") · có cờ vấn đề \(kept.filter(\.hasIssue).count)
        - Độ trễ p50 \(p50Ms / 1000)s · p95 \(p95Ms / 1000)s (cả kỳ)
        - Công cụ đã gọi: \(toolCounts.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))

        ## Từng lượt, theo thời gian

        """
        func clip(_ s: String) -> String {
            let t = SecretMasker.mask(s).replacingOccurrences(of: "\n", with: " ")
            return t.count > perText ? String(t.prefix(perText)) + "…" : t
        }
        var included = 0
        for t in kept {
            let flags = t.issueLabels.isEmpty ? "" : " · " + t.issueLabels.joined(separator: " · ")
            let tools = t.tools.isEmpty ? "" : " · công cụ: \(t.tools.joined(separator: ", "))"
            let block = """
            ### Lượt \(t.id) (hội thoại \(t.conversationId), \(t.createdAt.map { f.string(from: $0) } ?? "?"), \(t.model), \(t.elapsedMs / 1000)s\(flags)\(tools))
            Sếp: \(clip(t.input))
            Soul: \(t.output.isEmpty ? "(không trả lời)" : clip(t.output))


            """
            if out.count + block.count > maxChars { break }
            out += block
            included += 1
        }
        if included < kept.count { out += "_(còn \(kept.count - included) lượt không đưa vào vì giới hạn độ dài)_\n" }
        return out
    }
}

public extension SoulMySQLClient {
    static let scanSteps = ["Kết nối DB chỉ đọc", "Đọc lượt chat", "Đọc công cụ đã gọi", "Đọc đề xuất ký ức", "Tổng hợp"]

    /// Reads the period [from, to) (UTC in the database). `progress(step)` is called before each step of `scanSteps`.
    static func scanUsage(paths: LabPaths, from: Date, to: Date, limit: Int = 3000, progress: @Sendable (Int) -> Void = { _ in }) throws -> UsageScan {
        progress(0)
        let conn = try MySQLConnection.open(paths: paths)
        let utc = DateFormatter()
        utc.timeZone = TimeZone(identifier: "UTC")
        utc.locale = Locale(identifier: "en_US_POSIX")
        utc.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let a = utc.string(from: from), b = utc.string(from: to)
        let range = "created_at >= '\(a)' AND created_at < '\(b)'"

        progress(1)
        let turnRows = try queryTSV(conn, sql: """
        SELECT id, DATE_FORMAT(created_at, '%Y-%m-%d %H:%i:%s'), COALESCE(status, ''), REPLACE(REPLACE(COALESCE(error, ''), '\\t', ' '), '\\n', ' '),
               COALESCE(model, ''), COALESCE(elapsed_ms, 0),
               REPLACE(TO_BASE64(LEFT(COALESCE(input, ''), 3000)), '\\n', ''),
               REPLACE(TO_BASE64(LEFT(COALESCE(output, ''), 3000)), '\\n', ''), COALESCE(conversation_id, 0)
        FROM conversation_turns WHERE \(range) ORDER BY id LIMIT \(limit);
        """)
        func b64(_ s: String) -> String { Data(base64Encoded: s).flatMap { String(data: $0, encoding: .utf8) } ?? "" }
        var turns: [UsageTurn] = turnRows.compactMap { r in
            guard r.count >= 9, let id = Int64(r[0]) else { return nil }
            var t = UsageTurn(id: id, createdAt: utc.date(from: r[1]), input: b64(r[6]), output: b64(r[7]), status: r[2], error: r[3],
                              model: r[4], elapsedMs: Int(r[5]) ?? 0)
            t.conversationId = Int64(r[8]) ?? 0
            return t
        }
        var index: [Int64: Int] = [:]
        for (i, t) in turns.enumerated() { index[t.id] = i }

        progress(2)
        // Statuses seen on the real database (02/12/2026): ok, error, and for `de_xuat_ky_uc` proposed / duplicate / rejected.
        // A refused memory proposal is the «Ký ức động» gate's signal, not a tool error.
        // Some `args_json` are cut mid-string (3/261 on 02/12/2026): JSON_EXTRACT on them fails the whole query, so it is guarded.
        var toolCounts: [String: Int] = [:]
        let toolSQL = """
        SELECT COALESCE(conversation_turn_id, 0), tool, status,
               REPLACE(REPLACE(LEFT(COALESCE(IF(JSON_VALID(args_json), JSON_UNQUOTE(JSON_EXTRACT(args_json, '$.topic')), NULL), ''), 120), '\\t', ' '), '\\n', ' ')
        FROM tool_calls WHERE \(range);
        """
        for r in (try? queryTSV(conn, sql: toolSQL)) ?? [] {
            guard r.count >= 4 else { continue }
            toolCounts[r[1], default: 0] += 1
            guard let id = Int64(r[0]), let i = index[id] else { continue }
            turns[i].tools.append(r[1])
            if r[1] == "de_xuat_ky_uc" {
                turns[i].memoryProposed = true
                if r[2] == "rejected" { turns[i].memoryRejected = true; turns[i].memoryReason = r[3].isEmpty ? "cổng từ chối" : "cổng từ chối “\(r[3])”" }
            } else if r[2] != "ok" {
                turns[i].toolErrors += 1
            }
        }

        progress(3)
        // Candidates the owner himself refused (memory_candidates has rejected_at, no status column).
        for r in (try? queryTSV(conn, sql: """
        SELECT conversation_turn_id, REPLACE(REPLACE(LEFT(COALESCE(rejection_reason, ''), 160), '\\t', ' '), '\\n', ' ')
        FROM memory_candidates WHERE rejected_at IS NOT NULL AND \(range);
        """)) ?? [] {
            guard r.count >= 2, let id = Int64(r[0]), let i = index[id] else { continue }
            turns[i].memoryProposed = true
            turns[i].memoryRejected = true
            turns[i].memoryReason = r[1].isEmpty ? "sếp từ chối" : "sếp từ chối: \(r[1])"
        }

        progress(4)
        return UsageScan(from: from, to: to, turns: turns, toolCounts: toolCounts)
    }
}

// MARK: - «Vòng nhận xét cải tiến»: a model reads the digest and proposes improvement items

public struct UsageProposal: Identifiable, Equatable, Sendable, Codable {
    public var id: String { title }
    public let title: String
    public let problem: String
    public let evidence: [Int64]
    public let gate: String
    public let fix: String
    public let kind: String
    /// What a good answer must do, written so a judge can check it (the ticket re-tests against these).
    public let expectations: [String]

    public var itemKind: ItemKind { ItemKind(rawValue: kind) ?? .fix }

    enum CodingKeys: String, CodingKey { case title, problem, evidence, gate, fix, kind, expectations }

    public init(title: String, problem: String, evidence: [Int64], gate: String, fix: String, kind: String, expectations: [String] = []) {
        self.title = title; self.problem = problem; self.evidence = evidence; self.gate = gate; self.fix = fix; self.kind = kind
        self.expectations = expectations
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decode(String.self, forKey: .title)
        problem = (try? c.decode(String.self, forKey: .problem)) ?? ""
        gate = (try? c.decode(String.self, forKey: .gate)) ?? ""
        fix = (try? c.decode(String.self, forKey: .fix)) ?? ""
        kind = (try? c.decode(String.self, forKey: .kind)) ?? "fix"
        expectations = (try? c.decode([String].self, forKey: .expectations)) ?? []
        // Models write turn numbers as numbers, as «Lượt 12», or mix both in one list.
        var ids: [Int64] = []
        if var list = try? c.nestedUnkeyedContainer(forKey: .evidence) {
            while !list.isAtEnd {
                if let n = try? list.decode(Int64.self) { ids.append(n) }
                else if let t = try? list.decode(String.self) { if let n = Int64(t.filter(\.isNumber)) { ids.append(n) } }
                else if let d = try? list.decode(Double.self) { ids.append(Int64(d)) }
                else if (try? list.decodeNil()) == true { continue }
                else { break }   // an object or a list: a failed decode does not move on, so stop here
            }
        }
        evidence = ids
    }
}

public enum UsageReview {
    public static func prompt(digest: String, gates: [LevelGateRow], level: Int) -> String {
        let gateLines = gates.filter { $0.level == level }.map { "- \($0.name): \($0.threshold)" }.joined(separator: "\n")
        return """
        Em là người nhận xét chất lượng cho Soul (trợ lý AI cá nhân của sếp). Dưới đây là các lượt chat thật sếp chọn gửi: sếp nhắn gì,
        Soul trả lời gì, kèm cờ lỗi / chậm / công cụ lỗi / ký ức bị từ chối nếu có. Soul đang ở cấp \(level), các cửa cần qua:
        \(gateLines)

        Đọc TỪNG lượt, kể cả lượt không có cờ nào, và đánh giá cách trả lời:
        - Hiểu đúng ý sếp chưa (kể cả ý ngầm, ngữ cảnh các lượt trước trong cùng hội thoại).
        - Thông tin đúng hay bịa; có nói rõ khi không biết.
        - Đủ ý hay thừa, dài dòng; trình bày dễ đọc chưa.
        - Giọng văn, xưng “em” gọi “sếp”, tự nhiên chưa.
        - Có dùng đúng công cụ khi cần (tra web, đồng hồ, lịch sử, ký ức…), có gọi thừa không.
        - Tốc độ: lượt nào chậm mà không đáng.

        Trả lời bằng tiếng Việt, ngắn gọn:
        1. Điểm từng tiêu chí trên thang 1–5 kèm một câu lý do, dẫn số lượt.
        2. Những điểm tốt nên giữ.
        3. Tối đa 8 đề xuất cải tiến, mỗi đề xuất dựa trên lượt cụ thể.
        Không bịa số liệu ngoài dữ liệu dưới đây. Chỉ đọc, không sửa file.

        Cuối cùng ĐÚNG MỘT khối ```json là mảng đề xuất, mỗi mục:
        {"title": "tên ngắn", "problem": "vấn đề thấy được", "evidence": [số lượt], "gate": "tên cửa hoặc “chất lượng”",
         "fix": "hướng sửa", "kind": "fix|capability|data|eval|doc",
         "expectations": ["điều câu trả lời đúng PHẢI làm, viết để người chấm kiểm được từng ý", "…"]}
        “expectations” là 2–5 ý; sau khi sửa, lab gửi lại đúng các tin nhắn ở “evidence” cho Soul và nhờ người chấm kiểm từng ý.

        \(digest)
        """
    }

    /// The last ```json block of the answer (or the whole answer when it is a bare array).
    public static func parseProposals(_ text: String) -> [UsageProposal] {
        var candidates: [String] = []
        let parts = text.components(separatedBy: "```")
        for (i, part) in parts.enumerated() where i % 2 == 1 {
            var body = part
            if body.hasPrefix("json") { body.removeFirst(4) }
            candidates.append(body)
        }
        candidates.append(text)
        for c in candidates.reversed() {
            let trimmed = c.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let start = trimmed.firstIndex(of: "["), let end = trimmed.lastIndex(of: "]"), start < end,
                  let data = String(trimmed[start...end]).data(using: .utf8),
                  let list = try? JSONDecoder().decode([UsageProposal].self, from: data), !list.isEmpty else { continue }
            return list
        }
        return []
    }

    /// The comment part of the answer (everything before the json block).
    public static func commentary(_ text: String) -> String {
        (text.components(separatedBy: "```").first ?? text).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
