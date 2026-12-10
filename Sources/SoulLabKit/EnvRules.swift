import Foundation

/// A fact about the machine the projects share (codex-server, ports, Docker, Tailscale…), written by an AI for the AIs that
/// plan, code and review tickets. Owner 10/12/2026: the owner never writes these; an AI proposes or writes them, the owner
/// approves, switches off or deletes. Lingora #31 guessed codex-server's protocol because no brief said how to call it.
public struct EnvRule: Codable, Equatable, Sendable, Identifiable {
    public enum Status: String, Codable, Sendable { case pending, active }

    public var id: String
    /// A few words the AI names it with («Gọi codex-server»), shown folded on the screen; nil in rules from before titles.
    public var title: String?
    /// `KHI … · LÀM … · KIỂM … · VÌ … (nguồn)`, written for a model to follow.
    public var text: String
    /// Project ids it applies to; empty = every project.
    public var projects: [String]
    /// Roles that read it (`EnvRuleRole`); empty = every role.
    public var roles: [String]
    /// Where it was checked (files, ticket).
    public var source: String
    /// The model that wrote it.
    public var author: String
    public var createdAt: Date
    public var status: Status
    public var enabled: Bool

    public init(id: String = UUID().uuidString, title: String? = nil, text: String, projects: [String] = [], roles: [String] = [], source: String,
                author: String, createdAt: Date = Date(), status: Status = .pending, enabled: Bool = true) {
        self.id = id; self.title = title; self.text = text; self.projects = projects; self.roles = roles; self.source = source
        self.author = author; self.createdAt = createdAt; self.status = status; self.enabled = enabled
    }

    /// The title, or for a rule without one the situation after «KHI» (up to the first «·»).
    public var heading: String {
        if let t = title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        var s = text.components(separatedBy: "·").first ?? text
        if s.uppercased().hasPrefix("KHI ") { s = String(s.dropFirst(4)) }
        s = s.trimmingCharacters(in: .whitespaces)
        return (s.prefix(1).uppercased() + s.dropFirst()).prefix(60).description
    }

    /// One line of a brief: the title, then the rule.
    var briefLine: String { "- \(heading): \(text)" }

    /// In the briefs of this project and role.
    public func applies(projectId: String, role: WorkerRole) -> Bool {
        status == .active && enabled
            && (projects.isEmpty || projects.contains(projectId))
            && (roles.isEmpty || roles.contains(EnvRuleRole(role).rawValue))
    }
}

/// The three kinds of brief a rule can be meant for.
public enum EnvRuleRole: String, CaseIterable, Sendable {
    case plan, code, review

    public init(_ role: WorkerRole) {
        switch role {
        case .implement: self = .code
        case .review: self = .review
        default: self = .plan
        }
    }

    public var label: String {
        switch self {
        case .plan: return "lập kế hoạch"
        case .code: return "code"
        case .review: return "review"
        }
    }
}

/// `<lab root>/env-rules.json`. A lab without the file starts from the checked seed.
public struct EnvRuleStore: Sendable {
    public let url: URL

    public init(paths: LabPaths) { url = paths.rootDir.appendingPathComponent("env-rules.json") }
    public init(url: URL) { self.url = url }

    public func load() -> [EnvRule] {
        guard let data = try? Data(contentsOf: url) else { return EnvRules.seed }
        var rules = (try? Self.decoder.decode([EnvRule].self, from: data)) ?? []
        // Seed rules saved before titles existed get theirs.
        for i in rules.indices where rules[i].title == nil {
            rules[i].title = EnvRules.seed.first { $0.id == rules[i].id && $0.text == rules[i].text }?.title
        }
        return rules
    }

    public func save(_ rules: [EnvRule]) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? Self.encoder.encode(rules) { try? data.write(to: url, options: .atomic) }
    }

    /// Proposals from a coder's or reviewer's report, waiting for the owner. A text already there (same words) is skipped.
    @discardableResult
    public func addProposals(_ proposals: [EnvRules.Proposal], source: String, author: String) -> Int {
        guard !proposals.isEmpty else { return 0 }
        var rules = load()
        var added = 0
        for p in proposals where !rules.contains(where: { EnvRules.same($0.text, p.text) }) {
            rules.append(EnvRule(title: p.title, text: p.text, projects: p.projects, source: source, author: author))
            added += 1
        }
        if added > 0 { save(rules) }
        return added
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601; return e
    }()
    static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
}

public enum EnvRules {
    /// Heading of the section a coder or reviewer may end its report with.
    public static let proposalHeading = "LUẬT MÔI TRƯỜNG ĐỀ XUẤT"
    /// At most this many rules go into one brief, so it stays short.
    public static let briefLimit = 20

    /// The rules section of a brief, or nil when none applies. Tells the model how to propose a new one.
    public static func briefSection(_ rules: [EnvRule], projectId: String, role: WorkerRole) -> String? {
        let mine = rules.filter { $0.applies(projectId: projectId, role: role) }.prefix(briefLimit)
        var out = """
        ## Luật môi trường của máy (AI viết, sếp đã duyệt)
        Sự thật về máy và các dịch vụ dùng chung mà mọi project trong lab chạy trên đó. Làm theo khi gặp đúng tình huống; mâu thuẫn với quy tắc riêng của dự án hay lời sếp thì theo hai nguồn đó và nói rõ trong báo cáo.
        """
        if !mine.isEmpty {
            out += "\n" + mine.map(\.briefLine).joined(separator: "\n")
        }
        if role == .implement || role == .review {
            out += """


            Nếu lượt này bạn đối chiếu được một sự thật về môi trường chung mà luật trên chưa nói (địa chỉ, cổng, header, công cụ có hay không có trên máy, lệnh kiểm đúng), thêm cuối báo cáo, TRƯỚC dòng phán quyết nếu có, mục:
            \(proposalHeading):
            - [mọi project | <id project>] <Tiêu đề 2–6 chữ> | KHI <tình huống> · LÀM <việc cụ thể, giá trị thật> · KIỂM <lệnh tự kiểm> · VÌ <một vế> (<tệp hoặc ticket đã đối chiếu>)
            Chỉ ghi điều đã tự đọc hoặc tự chạy thấy, tối đa 2 dòng. Không ghi quy ước riêng của một repo (thứ đó thuộc AGENTS.md của repo), không ghi khoá hay mật khẩu. Không có gì mới thì bỏ hẳn mục này. Sếp duyệt rồi luật mới vào brief.
            """
        } else if mine.isEmpty {
            return nil
        }
        return out
    }

    /// Active rules for a project not registered yet (`projectId` nil: only the rules for every project) and one kind of brief.
    public static func lines(_ rules: [EnvRule], projectId: String?, role: EnvRuleRole) -> [String] {
        rules.filter { r in
            r.status == .active && r.enabled
                && (r.projects.isEmpty || projectId.map { r.projects.contains($0) } == true)
                && (r.roles.isEmpty || r.roles.contains(role.rawValue))
        }.prefix(briefLimit).map(\.briefLine)
    }

    /// For the idea room (lead and advisor): the project does not exist yet, so only the rules for every project. The design
    /// (stack, ports, AI calls, phone access, tests) has to fit the machine it will run on.
    public static func ideaSection(_ rules: [EnvRule]) -> String {
        let l = lines(rules, projectId: nil, role: .plan)
        guard !l.isEmpty else { return "" }
        return """
        ## Luật môi trường của máy (project mới sẽ chạy trên máy này)
        Khi bàn công nghệ, cổng, cách gọi AI, cách mở cho điện thoại hay cách test: đề xuất đúng theo các sự thật dưới, đừng đề xuất điều trái với chúng. Thiết kế cần một dịch vụ dùng chung mà luật chưa nói cách dùng thì đưa vào "questions".
        \(l.joined(separator: "\n"))
        """
    }

    /// For the AI that sets up a new project: the rules it builds on, and the ones the project uses written into its own
    /// AGENTS.md / `.env.example`, so a model working in the repo outside the lab knows them too (Lingora guessed codex-server).
    public static func birthSection(_ rules: [EnvRule], projectId: String) -> String {
        let l = lines(rules, projectId: projectId, role: .code)
        guard !l.isEmpty else { return "" }
        return """
        ## Luật môi trường của máy
        Dựng nền theo đúng các sự thật dưới. Phần nào project này dùng tới (gọi AI qua codex-server, cổng, Docker, mở cho điện thoại, lệnh kiểm), ghi cách làm cụ thể vào AGENTS.md, và biến môi trường kèm giá trị đúng vào `.env.example`, để AI làm việc trong repo cả khi không qua lab cũng biết. Không chép nguyên cả danh sách: chỉ phần project dùng.
        \(l.joined(separator: "\n"))
        """
    }

    public struct Proposal: Equatable, Sendable {
        public var title: String?
        public var text: String
        public var projects: [String]
        public init(title: String? = nil, text: String, projects: [String]) { self.title = title; self.text = text; self.projects = projects }
    }

    /// The lines under `LUẬT MÔI TRƯỜNG ĐỀ XUẤT:`, up to the next heading or the verdict line.
    public static func parseProposals(_ text: String) -> [Proposal] {
        var inside = false
        var out: [Proposal] = []
        for raw in text.components(separatedBy: .newlines) {
            let plain = raw.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "#", with: "").trimmingCharacters(in: .whitespaces)
            if plain.uppercased().hasPrefix(proposalHeading) { inside = true; continue }
            guard inside else { continue }
            if plain.isEmpty { continue }
            guard plain.hasPrefix("- ") else { inside = false; continue }
            var body = String(plain.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            var projects: [String] = []
            if body.hasPrefix("["), let close = body.firstIndex(of: "]") {
                let scope = body[body.index(after: body.startIndex)..<close].trimmingCharacters(in: .whitespaces)
                if !scope.lowercased().hasPrefix("mọi") {
                    projects = scope.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                }
                body = String(body[body.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            }
            var title: String?
            if let bar = body.range(of: "|"), !body[..<bar.lowerBound].uppercased().contains("KHI ") {
                let t = body[..<bar.lowerBound].trimmingCharacters(in: .whitespaces)
                title = t.isEmpty ? nil : String(t.prefix(60))
                body = String(body[bar.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
            guard body.count >= 20, body.uppercased().contains("KHI"), body.uppercased().contains("LÀM") else { continue }
            out.append(Proposal(title: title, text: String(body.prefix(600)), projects: projects))
            if out.count == 2 { break }
        }
        return out
    }

    static func same(_ a: String, _ b: String) -> Bool {
        func norm(_ s: String) -> String { s.lowercased().components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ") }
        return norm(a) == norm(b)
    }

    // MARK: «Nhờ AI thêm luật»

    /// A read-only pass: the model checks the owner's short idea against the real files, then writes or rewrites rules.
    public static func writerPrompt(idea: String, existing: [EnvRule], projects: [Project], workspace: String) -> String {
        let list = existing.isEmpty ? "(chưa có)" : existing.map { r in
            "- id `\(r.id)` «\(r.heading)» [\(r.status == .active ? (r.enabled ? "đang dùng" : "đang tắt") : "chờ duyệt")] [\(r.projects.isEmpty ? "mọi project" : r.projects.joined(separator: ", "))] \(r.text)"
        }.joined(separator: "\n")
        let repos = projects.map { "- `\($0.id)`: \($0.repoPath)" }.joined(separator: "\n")
        return """
        Bạn viết «luật môi trường» cho các AI lập kế hoạch, code và review trong My Lab. Người đọc luật là model, không phải người: viết câu mệnh lệnh, có giá trị thật (địa chỉ, cổng, header, lệnh), đủ để làm theo mà không phải đoán.

        Ý sếp muốn thêm:
        \(idea)

        Phiên chỉ đọc, không có ai trả lời câu hỏi: đừng hỏi lại. Thư mục làm việc là `\(workspace)`. Các repo của lab:
        \(repos)

        Việc cần làm:
        1. Đối chiếu ý trên với tệp thật (README, mã route, cấu hình, tệp `.env.example`, `dev-hub/projects.yml`…) hoặc lệnh chỉ đọc (`curl /health`, `tailscale status`, `docker ps`). Không đối chiếu được thì không viết luật đó.
        2. Đọc các luật đang có dưới đây. Ý đã có thì sửa luật cũ (ghi `replaces`), đừng thêm luật gần giống.
        3. Mỗi luật có tiêu đề 2–6 chữ nói nó về việc gì (ví dụ «Gọi codex-server», «Cổng của project»), và nội dung tối đa 3 dòng, đúng khuôn: `KHI <tình huống> · LÀM <việc cụ thể> · KIỂM <lệnh hoặc dấu hiệu tự kiểm> · VÌ <một vế> (<nguồn>)`.
        4. Không ghi khoá, mật khẩu, token, tên máy riêng hay địa chỉ tailnet: chỉ cách tra ra chúng.

        Luật đang có:
        \(list)

        Trả lời ngắn một câu bạn đã đối chiếu gì, rồi DUY NHẤT một khối ```json là mảng:
        [{"title": "Gọi codex-server", "text": "KHI … · LÀM … · KIỂM … · VÌ … (nguồn)", "projects": [] , "roles": [], "source": "tệp đã đọc", "replaces": null}]
        `projects` rỗng là mọi project; `roles` chọn trong "plan", "code", "review", rỗng là mọi vai; `replaces` là id luật cũ được thay hoặc null. Không có luật nào đối chiếu được thì trả `[]`.
        """
    }

    public struct Draft: Decodable, Equatable, Sendable {
        public var title: String?
        public var text: String
        public var projects: [String]?
        public var roles: [String]?
        public var source: String?
        public var replaces: String?
    }

    /// The JSON array of the writer's answer (fenced or bare); nil when there is none.
    public static func parseDrafts(_ answer: String) -> [Draft]? {
        var body = answer
        if let open = answer.range(of: "```json") ?? answer.range(of: "```"),
           let close = answer.range(of: "```", range: open.upperBound..<answer.endIndex) {
            body = String(answer[open.upperBound..<close.lowerBound])
        } else if let a = answer.firstIndex(of: "["), let b = answer.lastIndex(of: "]") {
            body = String(answer[a...b])
        }
        guard let data = body.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              let drafts = try? JSONDecoder().decode([Draft].self, from: data) else { return nil }
        let roles = Set(EnvRuleRole.allCases.map(\.rawValue))
        return drafts.compactMap { d in
            let t = d.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard t.count >= 20, t.uppercased().contains("KHI"), t.uppercased().contains("LÀM") else { return nil }
            var d = d
            d.text = String(t.prefix(600))
            d.title = d.title?.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60).description
            d.roles = d.roles?.filter { roles.contains($0) }
            return d
        }
    }

    /// The writer's drafts become rules waiting for the owner; one that replaces an older rule keeps its place and waits again.
    public static func merge(_ drafts: [Draft], into rules: [EnvRule], author: String, now: Date = Date()) -> [EnvRule] {
        var out = rules
        for d in drafts {
            let fresh = EnvRule(title: d.title, text: d.text, projects: d.projects ?? [], roles: d.roles ?? [], source: d.source ?? "", author: author, createdAt: now)
            if let old = d.replaces, let i = out.firstIndex(where: { $0.id == old }) {
                out[i] = fresh
            } else if !out.contains(where: { same($0.text, d.text) }) {
                out.append(fresh)
            }
        }
        return out
    }

    // MARK: Seed

    /// Checked on 10/12/2026 against the files named in each rule (Lingora #31–#34, soul-core, codex-server).
    public static let seed: [EnvRule] = {
        let at = ISO8601DateFormatter().date(from: "2026-12-10T00:00:00Z") ?? Date()
        var n = 0
        func rule(_ title: String, _ text: String, _ source: String, roles: [EnvRuleRole] = []) -> EnvRule {
            n += 1
            return EnvRule(id: "seed-\(n)", title: title, text: text, roles: roles.map(\.rawValue), source: source,
                    author: "claude-opus-5-5", createdAt: at, status: .active)
        }
        return [
            rule("Gọi codex-server", "KHI project cần gọi AI · LÀM gọi codex-server: từ máy `http://127.0.0.1:15600`; từ container `http://host.docker.internal:15600` kèm header `Host: codex-server.localhost`. `POST /chat` thân chỉ `{prompt, model?, reasoning?}` → `{ok, output}`, hoặc `POST /v1/chat/completions` kiểu OpenAI · KIỂM `curl -s http://127.0.0.1:15600/health` · VÌ host lạ bị 403 `invalid_host`, trường lạ bị 400 (codex-server `src/server.ts`, `src/schema.ts`; soul-core `ConfiguredProvider.php`)",
                 "codex-server src/server.ts, src/schema.ts; soul-core app/Modules/Conversation/ConfiguredProvider.php"),
            rule("Đọc dịch vụ dùng chung trước khi tích hợp", "KHI tích hợp với một dịch vụ dùng chung ở repo khác (codex-server, dev-hub…) · LÀM đọc README và mã route của repo đó ở chế độ chỉ đọc trước khi viết client, ghi giao thức kèm nguồn vào docs của project · KIỂM gọi thử một lần bằng `curl` với đúng thân và header client sẽ gửi · VÌ Lingora #31 đoán giao thức codex-server, sai cả header lẫn thân, tới Mốc 5 mới lộ",
                 "Lingora #31–#34", roles: [.plan, .code]),
            rule("Cổng của project", "KHI chọn cổng cho app hay dịch vụ · LÀM chỉ dùng khối cổng của project trong `~/Desktop/workspace/personal/dev-hub/projects.yml`, mở trên `127.0.0.1`; 20 cổng cuối của khối dành cho lab chụp màn · KIỂM `lsof -nP -iTCP:<cổng> -sTCP:LISTEN` trống trước khi dùng · VÌ các project chạy chung một máy",
                 "dev-hub/projects.yml; SoulLabKit LabShot.ports"),
            rule("Build và test Rust bằng Docker", "KHI cần build hay test Rust · LÀM máy không có `cargo`: chạy đúng lệnh kiểm của lab qua `docker run rust:1-bookworm` (mount thư mục `server`), thứ tự `cargo fmt --check` → `cargo clippy --all-targets -- -D warnings` → `cargo test` · KIỂM `command -v cargo` rỗng thì dùng Docker · VÌ `fmt` trượt thì clippy và test không chạy (Lingora #34 trượt 6 vòng vì vậy)",
                 "lab verify_commands của language-learn; Lingora #34", roles: [.code, .review]),
            rule("Lệnh kiểm trượt ở phần không sửa", "KHI lệnh kiểm trượt ở tệp bản vá không sửa · LÀM chạy cùng lệnh trên `main`; `main` cũng đỏ thì ghi vào báo cáo cho sếp, không vá phần của `main` trong nhánh mục · KIỂM `git stash` hoặc worktree sạch của `main` rồi chạy lại lệnh · VÌ Lingora #34: chính `main` đang đỏ (fmt, clippy, 1 test)",
                 "Lingora #34 báo cáo vòng 7", roles: [.code, .review]),
            rule("Mở app cho điện thoại qua Tailscale", "KHI cần mở app cho điện thoại · LÀM dùng Tailscale Serve trong tailnet: `tailscale serve status` trước, rồi `tailscale serve --bg --https=<cổng app> http://127.0.0.1:<cổng app>`; tên máy xem bằng `tailscale status` · KIỂM `curl https://<tên máy>.<tailnet>.ts.net:<cổng app>` trả 200 · VÌ các cổng HTTPS khác đã thuộc dịch vụ của project khác, không được ghi đè; không mở Funnel ra internet",
                 "Lingora README «Điện thoại qua Tailscale Serve»; tailscale serve status 10/12/2026"),
            rule("Gọi AI thật ít nhất một lần", "KHI code có gọi AI · LÀM test dùng AI giả, nhưng ghi vào mục «CẦN SẾP HOẶC LAB» một bước gọi thật kèm lệnh cụ thể (biến môi trường cần đặt, việc nào phải chạy, dấu hiệu thành công) · KIỂM log codex-server có request từ app · VÌ phần AI của Lingora chưa từng chạy thật suốt Mốc 2–5 mà không ai biết",
                 "Lingora #31–#34; DB ai_job 10/12/2026"),
        ]
    }()
}
