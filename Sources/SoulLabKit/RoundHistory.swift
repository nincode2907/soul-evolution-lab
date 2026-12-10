import Foundation

/// What each code round of a ticket changed, and what became of the review points it was asked to fix (owner 04/12/2026):
/// round N's own diff (against round N−1), and for every point of round N−1's review whether it was fixed — as judged by
/// the next reviewer, as claimed by the coder, or (tickets from before both existed) guessed from the files the round touched.
public enum RoundHistory {

    // MARK: Status of an earlier point

    public enum FollowUp: String, Codable, Sendable, CaseIterable {
        case fixed, partial, notFixed
        /// Guesses from the round's diff, for tickets without a judgment or a claim: never shown as «fixed».
        case touched, untouched

        public var label: String {
            switch self {
            case .fixed: return "đã sửa"
            case .partial: return "sửa một phần"
            case .notFixed: return "chưa sửa"
            case .touched: return "có đụng file"
            case .untouched: return "chưa đụng file"
            }
        }

        /// Reads «đã sửa», «sửa một phần», «chưa sửa» / «không sửa» (with or without accents in the right places).
        static func parse(_ raw: String) -> FollowUp? {
            let s = raw.lowercased()
            if s.hasPrefix("sửa một phần") || s.hasPrefix("một phần") || s.hasPrefix("partial") { return .partial }
            if s.hasPrefix("đã sửa") || s.hasPrefix("fixed") { return .fixed }
            if s.hasPrefix("chưa sửa") || s.hasPrefix("không sửa") || s.hasPrefix("not fixed") { return .notFixed }
            return nil
        }
    }

    /// Who said it: the reviewer of the next round (what the lab goes by), the coder (a claim), or the lab's guess.
    public enum Source: String, Codable, Sendable {
        case review, coder, guess
        public var label: String {
            switch self {
            case .review: return "người review chấm"
            case .coder: return "người code tự báo"
            case .guess: return "đoán theo file"
            }
        }
    }

    public struct Check: Codable, Equatable, Sendable {
        public var findingId: String
        public var status: FollowUp
        public var note: String
        public init(findingId: String, status: FollowUp, note: String) {
            self.findingId = findingId; self.status = status; self.note = note
        }
    }

    /// The reviewer's judgment of one earlier point, as stored.
    public struct Judgment: Codable, Equatable, Sendable {
        public var check: Check
        public var reviewId: Int64
        public var subRound: Int
    }

    /// What the screen shows for one earlier point.
    public struct Outcome: Equatable, Sendable {
        public var status: FollowUp
        public var source: Source
        public var note: String
        /// The coder's claim, shown next to the reviewer's judgment when both exist and differ.
        public var claim: Check?
    }

    // MARK: Parsing

    /// `7#1`, `7 # 1`: the ids of findings named in a piece of text.
    public static func findingIds(in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: #"(\d{1,9})\s*#\s*(\d{1,3})"#) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { "\(ns.substring(with: $0.range(at: 1)))#\(ns.substring(with: $0.range(at: 2)))" }
    }

    static let checkHeading = "CHẤM Ý CŨ"
    static let claimHeading = "BÁO CÁO TỪNG Ý"
    /// What the coder cannot do (a real-model measurement, a device test, a decision of the owner): listed apart, never a finding.
    static let ownerHeading = "CẦN SẾP HOẶC LAB"

    /// The heading of the reviewer's judgments (or of what is left to the owner or the lab): it ends the finding before it,
    /// so the lines under it are not read as part of it.
    public static func isCheckHeading(_ line: String) -> Bool {
        let plain = line.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "#", with: "").trimmingCharacters(in: .whitespaces).uppercased()
        return plain.hasPrefix(checkHeading) || plain.hasPrefix(claimHeading) || plain.hasPrefix(ownerHeading) || plain.hasPrefix(EnvRules.proposalHeading)
    }

    // MARK: Chains of «NỐI TIẾP»

    /// From this many reviews in a row on the same point, the screen warns the owner and the reviewer's own stopping rule
    /// applies (owner 09/12/2026: #30 and #20 went 4–7 rounds on edge cases of edge cases).
    public static let chainWarnAt = 3

    /// How many reviews in a row have raised this point: 1 = a new point, 2 = raised once more («NỐI TIẾP»), …
    public static func chainLength(_ f: ReviewFinding, all: [ReviewFinding]) -> Int {
        let byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var n = 1
        var cur = f
        var seen: Set<String> = [f.id]
        while !cur.continues.isEmpty, let prev = byId[cur.continues], seen.insert(prev.id).inserted {
            n += 1
            cur = prev
        }
        return n
    }

    /// The owner-facing warning for a long chain, nil while it is short.
    public static func chainWarning(_ f: ReviewFinding, all: [ReviewFinding]) -> String? {
        let n = chainLength(f, all: all)
        guard n >= chainWarnAt else { return nil }
        return "Ý này đã nêu qua \(n) vòng review liền: phần còn lại thường là ca hiếm. Cân nhắc Bỏ qua, hoặc đổi cách làm."
    }

    /// Lines of the form `- 7#1: đã sửa — <căn cứ>`, from the reviewer («CHẤM Ý CŨ») or the coder («BÁO CÁO TỪNG Ý»).
    /// Only ids in `known` are kept (a number the model made up is dropped); the last line about an id wins.
    public static func parseChecks(_ text: String, known: Set<String>) -> [Check] {
        var out: [String: Check] = [:]
        var order: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "`", with: "").trimmingCharacters(in: .whitespaces)
            guard let r = line.range(of: #"^(?:[-•]\s*|\d{1,2}[.)]\s*)?(?:Ý\s*)?(\d{1,9}\s*#\s*\d{1,3})\s*[:—–-]\s*"#, options: .regularExpression) else { continue }
            guard let id = findingIds(in: String(line[r])).first, known.isEmpty || known.contains(id) else { continue }
            let rest = String(line[r.upperBound...])
            guard let status = FollowUp.parse(rest) else { continue }
            var note = rest
            for word in ["sửa một phần", "một phần", "đã sửa", "chưa sửa", "không sửa"] where note.lowercased().hasPrefix(word) {
                note = String(note.dropFirst(word.count)); break
            }
            note = note.trimmingCharacters(in: CharacterSet(charactersIn: " —–-:;,."))
            if out[id] == nil { order.append(id) }
            out[id] = Check(findingId: id, status: status, note: note)
        }
        return order.compactMap { out[$0] }
    }

    // MARK: Briefs

    /// Owner-facing name of a point: «ý 2 vòng 1».
    public static func pointName(_ f: ReviewFinding, reviews: [ReviewRecord]) -> String {
        let sub = reviews.first { $0.id == f.reviewId }?.subRound
        return "ý \(f.index)\(sub.map { " vòng \($0 + 1)" } ?? "")"
    }

    /// The points the next round must fix, each with its id, and the per-point report the coder must end with.
    public static func reworkPoints(_ open: [ReviewFinding]) -> String {
        guard !open.isEmpty else { return "" }
        let list = open.map { f -> String in
            let loc = f.location.isEmpty ? "" : " (`\(f.location)`)"
            return "- [\(f.id)] [\(f.severity.rawValue)] \(f.headline)\(loc)\n  \(f.displayText.replacingOccurrences(of: "\n", with: "\n  "))"
        }.joined(separator: "\n")
        return """
        \(list)

        Cuối báo cáo, thêm mục \(claimHeading) với đúng một dòng cho mỗi ý ở trên (sếp đọc mục này để biết vòng này sửa được gì):
        \(claimHeading):
        - <mã ý, ví dụ \(open[0].id)>: đã sửa | sửa một phần | không sửa — <file:dòng đã sửa, hoặc lý do không sửa>
        """
    }

    /// For the reviewer of round N+1: the points of round N's review the coder was asked to fix, to be judged one by one.
    /// `since`: the commit the previous round ended at; this round's own code is `since..HEAD`, and only that code may raise new points.
    /// `all`: every finding of the ticket, to say how many reviews in a row each point has already been raised.
    /// Before an accept the reviewer reads the whole ticket once: Lingora #34 was accepted on its last round's code alone, and
    /// the next full read found 7 points, one severe. Only severe ones from older rounds may block, so the loop still ends.
    public static func recheckInstruction(_ previous: [ReviewFinding], since: String? = nil, all: [ReviewFinding] = []) -> String {
        guard !previous.isEmpty else { return "" }
        let list = previous.map { f -> String in
            let n = chainLength(f, all: all)
            let rounds = n >= 2 ? " — đã nêu qua \(n) vòng review" : ""
            return "- \(f.id) [\(f.severity.rawValue)] \(f.headline)\(f.location.isEmpty ? "" : " (`\(f.location)`)")\(rounds)"
        }.joined(separator: "\n")
        let roundCode = since.map { "Mã của vòng này là phần chênh `git diff \($0) HEAD`; tệp diff bên dưới là cả ticket, chỉ để tham khảo.\n" } ?? ""
        return """
        Vòng code trước, người review đã nêu các ý dưới đây và sếp yêu cầu sửa. Trước khi nêu phát hiện mới, chấm lại từng ý trên mã hiện tại:
        \(list)

        Mở đầu câu trả lời bằng mục này (một dòng cho mỗi ý, đúng mã ý):
        \(checkHeading):
        - <mã ý>: đã sửa | sửa một phần | chưa sửa — <một câu căn cứ, kèm file:dòng>

        Ý cũ chưa sửa xong thì nêu lại thành một phát hiện, thêm dòng `NỐI TIẾP: <mã ý cũ>` trong phát hiện đó. Phát hiện mới hẳn thì không có dòng này.
        \(roundCode)Từ vòng này, phát hiện MỚI chỉ được nêu khi do mã của vòng này gây ra. Đừng đòi mở rộng tiếp những gì vòng trước đã làm đủ (ví dụ: đã khôi phục cuộn thì không đòi thêm tab, bước, ô đang chọn…): những ý như vậy là NGOÀI phạm vi.
        Trừ một lần đọc lại trước khi accept: nếu định accept, đọc lướt lại cả tệp diff của ticket một lần. Lỗi NẶNG ở mã vòng cũ mà chưa review nào nêu (hỏng luồng chính, sai hay mất dữ liệu, build hoặc test vỡ) vẫn được nêu ở mức nặng và tính vào giới hạn 3 ý dưới đây. Ý vừa hoặc nhẹ ở mã vòng cũ thì ghi nhẹ, NÊN: có thể bỏ qua, để sếp chọn có tách ticket hay không.

        Giới hạn để vòng lặp có điểm dừng (bạn tự áp, lab không hạ mức hộ):
        - Vòng này nêu tối đa 3 ý nặng hoặc vừa MỚI. Nhiều hơn thì giữ 3 ý chặn merge rõ nhất, các ý còn lại ghi nhẹ.
        - Ý cũ đã nêu qua 2 vòng review trở lên (xem ghi chú bên cạnh mã ý) mà vẫn chưa xong: phần còn lại thường là ca biên của ca biên. Chỉ nêu lại ở mức nặng hoặc vừa khi dòng KỊCH BẢN chỉ ra được người dùng bình thường gặp nó mà không cần sự cố nào khác xảy ra cùng lúc. Không chỉ ra được thì ghi nhẹ, NÊN: có thể bỏ qua.
        - Ý đã nêu qua \(chainWarnAt) vòng review trở lên: đừng nêu thêm biến thể của ca cũ. Nếu mỗi vòng sửa lại đẻ ra một ca mới ngay sát ca trước, nói thẳng một lần rằng hướng sửa đang không hội tụ và đề nghị cách làm đơn giản hơn (hoặc để sếp chọn, ghi ở mục \(ownerHeading)), thay vì mở thêm một vòng vá.
        """
    }

    // MARK: Commit subject of a round

    /// «#26 vòng 3 (sửa 8#1, 8#2, 8#3): Chọn được cả cửa sổ khi đang chọn vùng»: the goal comes from the approved plan card
    /// when it names one (the ticket's title is often the owner's raw complaint), and the points say what this round was for.
    public static func commitSubject(itemId: Int64, sub: Int, title: String, planCard: String?, fixed: [String]) -> String {
        let goal = planCard.flatMap(planGoal) ?? title
        let points = fixed.isEmpty ? "" : " (sửa \(fixed.prefix(5).joined(separator: ", "))\(fixed.count > 5 ? "…" : ""))"
        return "#\(itemId) vòng \(sub + 1)\(points): \(goal)"
    }

    /// The goal in the plan card's heading «# Thẻ kế hoạch — Mục #26: chọn được cả cửa sổ…», first letter capitalised.
    public static func planGoal(_ card: String) -> String? {
        for line in card.components(separatedBy: .newlines) where line.hasPrefix("# ") {
            guard let r = line.range(of: #"Mục\s*#\d+\s*:\s*"#, options: .regularExpression) else { continue }
            let goal = line[r.upperBound...].trimmingCharacters(in: .whitespaces)
            if !goal.isEmpty { return goal.prefix(1).uppercased() + goal.dropFirst() }
        }
        return nil
    }

    /// A round's commit subject, old shape («Vòng 3: …») or new («#26 vòng 3 (sửa …): …»).
    static func isRoundSubject(_ subject: String, round sub: Int) -> Bool {
        subject.hasPrefix("Vòng \(sub + 1):") || subject.range(of: #"^#\d+ vòng \#(sub + 1)[ :(]"#, options: .regularExpression) != nil
    }

    // MARK: Rounds and their diffs

    /// One code round: the commits its own diff runs between. `from` is the previous round's end (or the ticket's base,
    /// compared from the merge base); `to` is nil when the lab never wrote down where the round ended.
    public struct Span: Equatable, Sendable, Identifiable {
        public var subRound: Int
        public var from: String
        public var to: String?
        public var firstRound: Bool
        public var id: Int { subRound }
    }

    /// Where each round ended: the coder's report (commit at the end of the round), else the commit its review read, else the
    /// commit the lab made with subject «Vòng N: …» (`log` newest first). The last round ends at `head` (later fixes and
    /// «Kiểm lại» commits belong to it).
    public static func spans(base: String, subRound: Int, reports: [WorkerReport], reviews: [ReviewRecord], head: String?,
                             log: [(commit: String, subject: String)] = []) -> [Span] {
        guard subRound >= 0 else { return [] }
        var out: [Span] = []
        var from = base
        for sub in 0...subRound {
            var end: String?
            if sub == subRound, let head, !head.isEmpty, head != "-" {
                end = head
            } else {
                end = reports.last { $0.subRound == sub && !$0.commit.isEmpty }?.commit
                    ?? reviews.last { $0.subRound == sub && !$0.commit.isEmpty && $0.commit != "-" }?.commit
                    ?? log.first { isRoundSubject($0.subject, round: sub) }?.commit
            }
            out.append(Span(subRound: sub, from: from, to: end, firstRound: sub == 0))
            if let end { from = end }
        }
        return out
    }

    /// Path part of a finding's location (`Dir/File.swift:12` → `Dir/File.swift`).
    public static func filePart(_ location: String) -> String {
        location.replacingOccurrences(of: #":\d+(?:-\d+)?$"#, with: "", options: .regularExpression)
    }

    /// The file of `touched` a finding points at (full path, or just the file name when the reviewer wrote only that).
    public static func matchFile(_ location: String, in touched: [String]) -> String? {
        let file = filePart(location)
        guard !file.isEmpty else { return nil }
        return touched.first { $0 == file || $0.hasSuffix("/" + file) || file.hasSuffix("/" + $0) }
    }

    /// What became of `f` in the round that was asked to fix it.
    public static func outcome(of f: ReviewFinding, judgment: Judgment?, coderText: String?, touched: [String]?) -> Outcome? {
        let claim = coderText.flatMap { parseChecks($0, known: [f.id]).first }
        if let j = judgment {
            return Outcome(status: j.check.status, source: .review, note: j.check.note, claim: claim.flatMap { $0.status == j.check.status ? nil : $0 })
        }
        if let claim { return Outcome(status: claim.status, source: .coder, note: claim.note, claim: nil) }
        guard let touched else { return nil }
        if let hit = matchFile(f.location, in: touched) {
            return Outcome(status: .touched, source: .guess, note: hit, claim: nil)
        }
        return f.location.isEmpty ? nil : Outcome(status: .untouched, source: .guess, note: "", claim: nil)
    }

    // MARK: Storage

    public static let judgmentKind = "finding_check"

    public static func saveJudgments(db: LabDatabase, projectId: String, itemId: Int64, reviewId: Int64, subRound: Int, _ checks: [Check]) {
        for c in checks {
            let j = Judgment(check: c, reviewId: reviewId, subRound: subRound)
            guard let data = try? JSONEncoder().encode(j) else { continue }
            _ = try? db.appendRecord(projectId: projectId, itemId: itemId, kind: judgmentKind, key: c.findingId, payloadJSON: String(decoding: data, as: UTF8.self))
        }
    }

    /// The latest judgment of each earlier point, by finding id.
    public static func judgments(db: LabDatabase, itemId: Int64) -> [String: Judgment] {
        var out: [String: Judgment] = [:]
        for r in (try? db.records(kind: judgmentKind, itemId: itemId)) ?? [] {
            if let j = try? JSONDecoder().decode(Judgment.self, from: Data(r.payloadJSON.utf8)) { out[j.check.findingId] = j }
        }
        return out
    }

    /// The points round `sub` was asked to fix: those of the last review of an earlier round that the owner kept («Sửa»),
    /// or that were later judged. Empty for round 1.
    public static func pointsFor(round sub: Int, reviews: [ReviewRecord], findings: [ReviewFinding]) -> (review: ReviewRecord, points: [ReviewFinding])? {
        guard sub > 0, let r = reviews.last(where: { $0.subRound == sub - 1 }) else { return nil }
        let pts = findings.filter { $0.reviewId == r.id && $0.disposition != .rejected }
        return pts.isEmpty ? nil : (r, pts)
    }
}

// MARK: Git

extension RoundHistory {
    /// The patch of one round: `from...to` for round 1 (from the merge base, so a later «kéo main» does not show up), `from..to`
    /// after. Limited to the ticket's own files when they are known: changes that came in from main are not the round's.
    /// Runs in any checkout of the repo (worktrees share the objects), so it still works after the worktree is gone.
    public static func patch(gitDir: String, span: Span, files: [String] = []) -> String? {
        guard let to = span.to, let git = GitInspector.gitBinary() else { return nil }
        let range = span.firstRound ? "\(span.from)...\(to)" : "\(span.from)..\(to)"
        var args = ["-C", gitDir, "diff", "--no-color", range]
        if !files.isEmpty { args += ["--"] + files }
        guard let out = try? ProcessRunner.run(executable: git, arguments: args, timeoutSeconds: 20), out.exitCode == 0 else { return nil }
        return out.stdout
    }

    /// Files the whole ticket changes, `base...head`.
    public static func ticketFiles(gitDir: String, base: String, head: String) -> [String] {
        guard let git = GitInspector.gitBinary(),
              let out = try? ProcessRunner.run(executable: git, arguments: ["-C", gitDir, "diff", "--name-only", "\(base)...\(head)"], timeoutSeconds: 15),
              out.exitCode == 0 else { return [] }
        return out.stdout.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// `base..head` commits, newest first, short hash and subject: the fallback for rounds with no recorded end.
    public static func log(gitDir: String, base: String, head: String) -> [(commit: String, subject: String)] {
        guard let git = GitInspector.gitBinary(),
              let out = try? ProcessRunner.run(executable: git, arguments: ["-C", gitDir, "log", "--format=%h%x09%s", "\(base)..\(head)"], timeoutSeconds: 15),
              out.exitCode == 0 else { return [] }
        return out.stdout.components(separatedBy: .newlines).compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        }
    }
}
