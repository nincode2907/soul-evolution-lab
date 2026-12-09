import Foundation

/// The independent review of step 5 of a round, as it is run today:
/// `agy -p "<prompt>" --model gemini-4-neon-medium --mode plan --print-timeout 900s`, started in the worktree.
/// Headless, `agy` cannot run commands, so the diff is saved to a file inside the worktree and the prompt names that file.
public enum ReviewAdapter {
    public static let defaultModel = "gemini-4-neon-medium"
    public static let defaultTimeoutSeconds = 900
    public static let verifiedOn = "21/11/2026: một lượt gọi thật trả lời đúng dòng yêu cầu, thoát 0, chữ thuần (không JSON)"

    /// The exact argument list (the prompt must directly follow `-p`). No `--output-format`, no `--sandbox`: the owner's command has neither.
    public static func invocation(model: String = defaultModel, prompt: String, timeoutSeconds: Int = defaultTimeoutSeconds) -> [String] {
        ["-p", prompt, "--model", model, "--mode", "plan", "--print-timeout", "\(timeoutSeconds)s"]
    }

    /// Saves the diff where the reviewer can read it and git will not commit it: a file in the worktree that is excluded in `info/exclude`.
    /// Returns the path relative to the worktree.
    public static func writeDiffFile(worktreePath: String, patch: String, itemId: Int64, subRound: Int) throws -> String {
        let rel = ".soul-lab-review/item-\(itemId)-round-\(subRound).diff"
        let url = URL(fileURLWithPath: worktreePath).appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try patch.write(to: url, atomically: true, encoding: .utf8)
        if let git = GitInspector.gitBinary(),
           let out = try? ProcessRunner.run(executable: git, arguments: ["-C", worktreePath, "rev-parse", "--git-path", "info/exclude"], timeoutSeconds: 10),
           out.exitCode == 0 {
            var excludePath = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            if !excludePath.hasPrefix("/") { excludePath = (worktreePath as NSString).appendingPathComponent(excludePath) }
            let existing = (try? String(contentsOfFile: excludePath, encoding: .utf8)) ?? ""
            if !existing.contains(".soul-lab-review/") {
                try? FileManager.default.createDirectory(atPath: (excludePath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                try? (existing + (existing.hasSuffix("\n") || existing.isEmpty ? "" : "\n") + ".soul-lab-review/\n").write(toFile: excludePath, atomically: true, encoding: .utf8)
            }
        }
        return rel
    }

    // MARK: Parsing

    /// Finds the findings in a review. Three shapes are read: the numbered list `agy` wrote on 21/11 (`1. **[High] title**` with file links),
    /// the Vietnamese shape the lab's own prompt asks for (`1. \`file:dòng\` — mức vừa — …`), and plain numbered paragraphs that name a file.
    /// A numbered item that carries neither a severity nor a file is not a finding (it is a heading or a list of what was checked).
    public static func parseFindings(_ text: String, reviewId: Int64) -> [ReviewFinding] {
        var blocks: [[String]] = []
        for line in text.components(separatedBy: .newlines) {
            if line.range(of: #"^ {0,3}\d{1,2}[.)]\s+\S"#, options: .regularExpression) != nil {
                blocks.append([line])
            } else if line.range(of: #"^#{1,4}\s"#, options: .regularExpression) != nil || line.lowercased().contains("phán quyết:")
                        || RoundHistory.isCheckHeading(line) {
                blocks.append([])       // a heading or the verdict line ends the open item
            } else if var last = blocks.popLast() {
                if !last.isEmpty { last.append(line) }
                blocks.append(last)
            }
        }
        var out: [ReviewFinding] = []
        for block in blocks where !block.isEmpty {
            let body = block.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            let severity = severityOf(String(body.prefix(240)))
            let location = locationOf(body)
            guard severity != .unknown || !location.isEmpty else { continue }
            var f = ReviewFinding(reviewId: reviewId, index: out.count + 1, severity: severity, location: location, text: String(body.prefix(4000)))
            f.gist = field("Ý CHÍNH", in: body)
            let should = field("NÊN", in: body).lowercased()
            f.skippable = should.contains("bỏ qua") && !should.hasPrefix("sửa")
            f.continues = RoundHistory.findingIds(in: field("NỐI TIẾP", in: body)).first ?? ""
            f.outOfScope = field("PHẠM VI", in: body).lowercased().hasPrefix("ngoài")
            out.append(f)
        }
        return out
    }

    /// «Ý CHÍNH: …» / «NÊN: …» of one finding (bold or not), the rest of that line.
    static func field(_ name: String, in body: String) -> String {
        for line in body.components(separatedBy: .newlines) {
            let plain = line.replacingOccurrences(of: "*", with: "").trimmingCharacters(in: .whitespaces)
            let stripped = plain.replacingOccurrences(of: #"^(\d{1,2}[.)]\s*)?(\[[^\]]*\]\s*)?[-•]?\s*"#, with: "", options: .regularExpression)
            guard stripped.uppercased().hasPrefix(name.uppercased()) else { continue }
            let rest = stripped.dropFirst(name.count).drop { $0 == ":" || $0 == " " || $0 == "—" || $0 == "-" }
            return String(rest).trimmingCharacters(in: .whitespaces)
        }
        return ""
    }

    static func severityOf(_ head: String) -> ReviewFinding.Severity {
        let h = head.lowercased()
        if h.range(of: #"\b(high|critical|blocker)\b|nặng|nghiêm trọng"#, options: .regularExpression) != nil { return .major }
        if h.range(of: #"\b(medium|moderate)\b|mức vừa|\bvừa\b|trung bình"#, options: .regularExpression) != nil { return .medium }
        if h.range(of: #"\b(low|minor|nit)\b|nhẹ"#, options: .regularExpression) != nil { return .minor }
        return .unknown
    }

    static func locationOf(_ body: String) -> String {
        // A markdown link text or a bare path: `Name.ext:123` or `dir/Name.ext`.
        let pattern = #"[A-Za-z0-9_./-]+\.(?:php|swift|md|json|js|mjs|ts|sh|sql|py|yml|yaml|blade\.php)(?::\d+(?:-\d+)?)?"#
        guard let r = body.range(of: pattern, options: .regularExpression) else { return "" }
        return String(body[r])
    }

    /// The verdict line the lab's prompt asks for; shared with the older engine path.
    public static func verdict(_ text: String) -> String { ImprovementEngine.parseReviewVerdict(text) }

    /// A reply that is only an error message (the CLI printed it and still exited 0) is not a review.
    public static func looksLikeReview(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count > 40 else { return false }
        let lower = t.lowercased()
        if lower.hasPrefix("error") && !t.contains("\n") { return false }
        return true
    }
}

/// Whether the owner may press «Duyệt xong (Merge)» for the current round's review; the screen and Telegram read it, the
/// engine's Merge gates still apply after. Owner 08/12/2026: a review that is «chưa ưng» but none of whose points is left
/// open (the owner skipped them, or they are fixed) no longer forces an empty extra round; a «reject» or an unreadable
/// verdict still does.
public enum OwnerMergeReview: Equatable, Sendable {
    case accepted
    case ownerDecidedAll
    case blocked(String)

    public var allowed: Bool { if case .blocked = self { return false }; return true }

    /// `findings`: the points of `review` only.
    public static func evaluate(review: ReviewRecord?, findings: [ReviewFinding]) -> OwnerMergeReview {
        guard let review else { return .blocked("Bản hiện tại chưa có review.") }
        if review.verdict == "accept" { return .accepted }
        if review.verdict == "reject" { return .blocked("Người review bác bản này: làm vòng sau.") }
        if review.verdict == "unknown" { return .blocked("Review không có dòng PHÁN QUYẾT hợp lệ: review lại.") }
        let mine = findings.filter { $0.reviewId == review.id }
        if mine.isEmpty { return .blocked("Người review chưa ưng mà không nêu ý nào: làm vòng sau hoặc review lại.") }
        let open = mine.filter { $0.disposition == .open }.count
        // «Sửa» leaves a point open for the next round: Merge now would drop what the owner asked to fix.
        if open > 0 { return .blocked("Còn \(open) ý sếp giữ lại để sửa: làm vòng sau, hoặc Bỏ qua các ý đó để Merge.") }
        return .ownerDecidedAll
    }
}

/// Where a review stands for one item; the gate and the screen read it.
public struct ReviewStatus: Equatable, Sendable {
    public let passes: Int
    public let latest: ReviewRecord?
    public let currentCommit: Bool
    public let openFindings: [ReviewFinding]
    public let fixedSinceLatest: Bool
    public let findings: [ReviewFinding]

    /// What blocks Merge about the review, in one sentence each; empty = review is done.
    public var blockers: [String] {
        guard let latest else { return ["Chưa có review độc lập."] }
        var out: [String] = []
        if !currentCommit { out.append("Review gần nhất ở \(latest.commit), mã nay đã đổi: cần review lượt \(passes + 1).") }
        if !openFindings.isEmpty { out.append("\(openFindings.count) phát hiện chưa xử lý (sửa hoặc bác kèm lý do).") }
        if latest.verdict == "unknown" { out.append("Review không có dòng PHÁN QUYẾT hợp lệ.") }
        if latest.verdict == "reject" { out.append("Người review phán quyết reject.") }
        return out
    }

    public static func compute(reviews: [ReviewRecord], findings: [ReviewFinding], headCommit: String?) -> ReviewStatus {
        let latest = reviews.last
        let current: Bool = {
            guard let latest, let head = headCommit, !head.isEmpty, head != "-" else { return latest != nil }
            return latest.commit.hasPrefix(head) || head.hasPrefix(latest.commit)
        }()
        let ofLatest = latest.map { l in findings.filter { $0.reviewId == l.id } } ?? []
        return ReviewStatus(
            passes: reviews.count, latest: latest, currentCommit: current,
            openFindings: ofLatest.filter { $0.disposition == .open },
            fixedSinceLatest: ofLatest.contains { $0.disposition == .fixed } && !current,
            findings: ofLatest
        )
    }
}
