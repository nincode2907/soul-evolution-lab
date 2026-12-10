import Foundation
import Testing
@testable import SoulLabKit

@Suite("Từng vòng code: diff riêng của vòng, ý review cũ đã thành gì")
struct RoundHistoryTests {
    private func review(_ id: Int64, sub: Int, commit: String) -> ReviewRecord {
        ReviewRecord(id: id, projectId: "p", itemId: 26, subRound: sub, provider: "codex", model: "m", commit: commit, verdict: "revise", text: "", createdAt: "")
    }

    private func finding(_ rid: Int64, _ i: Int, _ loc: String) -> ReviewFinding {
        var f = ReviewFinding(reviewId: rid, index: i, severity: .medium, location: loc, text: "Chi tiết \(i)")
        f.gist = "Ý chính số \(i)."
        return f
    }

    @Test func readsTheReviewersJudgmentsOfEarlierPoints() {
        let text = """
        ## CHẤM Ý CŨ:
        - 7#1: đã sửa — `TweakContext.swift:198` ưu tiên Ticket đầy đủ.
        - **7#2**: sửa một phần — còn thiếu nút chụp lại
        - 7#3: chưa sửa
        - 9#1: đã sửa — ý không có trong danh sách
        """
        let checks = RoundHistory.parseChecks(text, known: ["7#1", "7#2", "7#3"])
        #expect(checks.map(\.findingId) == ["7#1", "7#2", "7#3"])
        #expect(checks.map(\.status) == [.fixed, .partial, .notFixed])
        #expect(checks[0].note == "TweakContext.swift:198 ưu tiên Ticket đầy đủ")
        #expect(checks[2].note.isEmpty)
    }

    @Test func readsTheCodersPerPointReport() {
        let text = "Đã sửa xong.\n\nBÁO CÁO TỪNG Ý:\n- 7#1: đã sửa — TweakContext.swift:198\n- 7#2: không sửa — cần sếp quyết\n"
        let checks = RoundHistory.parseChecks(text, known: [])
        #expect(checks.map(\.status) == [.fixed, .notFixed])
        #expect(checks[1].note == "cần sếp quyết")
    }

    @Test func aCarriedOverFindingNamesTheEarlierOne() {
        let text = """
        CHẤM Ý CŨ:
        - 7#1: đã sửa — ok
        - 7#3: chưa sửa — nút vẫn còn

        1. [vừa] Ý CHÍNH: Nút “Đang chọn vùng” vẫn hiện trong ảnh trước.
           NÊN: sửa
           NỐI TIẾP: 7#3
           Chi tiết: `Sources/App/ContentView.swift:140` vẫn vẽ nút.
        2. [nhẹ] Ý CHÍNH: Thiếu test cho cửa sổ phụ.
           NÊN: có thể bỏ qua
           Chi tiết: `Tests/TweakTests.swift:10`
        PHÁN QUYẾT: revise
        """
        let found = ReviewAdapter.parseFindings(text, reviewId: 8)
        #expect(found.count == 2)
        #expect(found[0].continues == "7#3")
        #expect(found[1].continues.isEmpty)
        #expect(found[0].location == "Sources/App/ContentView.swift:140")
    }

    @Test func checkLinesAfterAFindingAreNotPartOfIt() {
        let text = "1. [vừa] Ý CHÍNH: Lỗi A.\n   Chi tiết: `A.swift:1`\nCHẤM Ý CŨ:\n- 7#1: đã sửa — `B.swift:2`\n"
        let found = ReviewAdapter.parseFindings(text, reviewId: 8)
        #expect(found.count == 1)
        #expect(!found[0].text.contains("7#1"))
    }

    @Test func roundsEndWhereTheLabRecordedThem() {
        var r1 = WorkerReport(subRound: 0, by: "c", text: ""); r1.commit = "ff0c972"
        let reviews = [review(7, sub: 0, commit: "ff0c972"), review(8, sub: 1, commit: "1fdaa47")]
        let spans = RoundHistory.spans(base: "632b57c", subRound: 2, reports: [r1], reviews: reviews, head: "abc1234")
        #expect(spans.map(\.from) == ["632b57c", "ff0c972", "1fdaa47"])
        #expect(spans.map(\.to) == ["ff0c972", "1fdaa47", "abc1234"])
        #expect(spans.map(\.firstRound) == [true, false, false])
    }

    @Test func aRoundWithoutRecordsFallsBackToTheLabsCommitSubject() {
        let log = [(commit: "bbb", subject: "Vòng 2: tiêu đề"), (commit: "aaa", subject: "Vòng 1: tiêu đề")]
        let spans = RoundHistory.spans(base: "base", subRound: 1, reports: [], reviews: [], head: nil, log: log)
        #expect(spans.map(\.to) == ["aaa", "bbb"])
        let none = RoundHistory.spans(base: "base", subRound: 1, reports: [], reviews: [], head: "h", log: [])
        #expect(none[0].to == nil)
        #expect(none[1].from == "base")
    }

    @Test func thePointsOfARoundAreThoseOfThePreviousRoundsReview() {
        let reviews = [review(7, sub: 0, commit: "a"), review(8, sub: 1, commit: "b")]
        var skipped = finding(8, 4, "X.swift")
        skipped.disposition = .rejected
        let all = [finding(7, 1, "A.swift"), finding(7, 2, "B.swift"), finding(8, 1, "C.swift"), skipped]
        #expect(RoundHistory.pointsFor(round: 0, reviews: reviews, findings: all) == nil)
        #expect(RoundHistory.pointsFor(round: 1, reviews: reviews, findings: all)?.points.map(\.id) == ["7#1", "7#2"])
        #expect(RoundHistory.pointsFor(round: 2, reviews: reviews, findings: all)?.points.map(\.id) == ["8#1"])
        // No review in the round before: nothing was asked.
        #expect(RoundHistory.pointsFor(round: 3, reviews: reviews, findings: all) == nil)
    }

    @Test func theReviewerOutranksTheCoderAndTheGuess() {
        let f = finding(7, 1, "TweakContext.swift:198")
        let touched = ["Sources/SoulLabKit/Tweak/TweakContext.swift"]
        let judged = RoundHistory.Judgment(check: .init(findingId: "7#1", status: .partial, note: "còn thiếu"), reviewId: 8, subRound: 1)
        let coder = "BÁO CÁO TỪNG Ý:\n- 7#1: đã sửa — xong"

        let a = RoundHistory.outcome(of: f, judgment: judged, coderText: coder, touched: touched)
        #expect(a?.status == .partial)
        #expect(a?.source == .review)
        #expect(a?.claim?.status == .fixed)          // the coder said otherwise: shown next to it

        let b = RoundHistory.outcome(of: f, judgment: nil, coderText: coder, touched: touched)
        #expect(b?.status == .fixed)
        #expect(b?.source == .coder)

        let c = RoundHistory.outcome(of: f, judgment: nil, coderText: "Đã sửa xong.", touched: touched)
        #expect(c?.status == .touched)               // a guess is never «fixed»
        #expect(c?.source == .guess)
        #expect(c?.note == "Sources/SoulLabKit/Tweak/TweakContext.swift")

        let d = RoundHistory.outcome(of: f, judgment: nil, coderText: nil, touched: ["Other.swift"])
        #expect(d?.status == .untouched)
        #expect(RoundHistory.outcome(of: f, judgment: nil, coderText: nil, touched: nil) == nil)
    }

    @Test func briefsNameEachPointByItsId() {
        let pts = [finding(7, 1, "A.swift:3"), finding(7, 2, "")]
        let rework = RoundHistory.reworkPoints(pts)
        #expect(rework.contains("- [7#1] [vừa] Ý chính số 1. (`A.swift:3`)"))
        #expect(rework.contains("BÁO CÁO TỪNG Ý:"))
        let recheck = RoundHistory.recheckInstruction(pts)
        #expect(recheck.contains("- 7#2 [vừa] Ý chính số 2."))
        #expect(recheck.contains("CHẤM Ý CŨ:"))
        #expect(recheck.contains("NỐI TIẾP"))
        #expect(RoundHistory.recheckInstruction([]).isEmpty)
    }

    @Test func oldFindingsWithoutTheNewFieldStillDecode() throws {
        let json = #"{"reviewId":7,"index":1,"severity":"vừa","location":"A.swift","text":"t","disposition":"open","reason":"","gist":"g","skippable":false}"#
        let f = try JSONDecoder().decode(ReviewFinding.self, from: Data(json.utf8))
        #expect(f.continues.isEmpty)
        #expect(!f.outOfScope)
    }

    @Test func aFindingOutsideTheTicketIsMarkedSo() throws {
        let text = """
        1. [vừa] Ý CHÍNH: Ảnh sau mở sai tab con ở màn Cải tiến.
           PHẠM VI: ngoài
           NÊN: sửa
           Chi tiết: `Sources/App/ImprovementHubView.swift:29`
        2. [nặng] Ý CHÍNH: Chọn cả cửa sổ không tắt chế độ sửa.
           **PHẠM VI:** trong
           NÊN: sửa
           Chi tiết: `Sources/App/TweakCenter.swift:259`
        PHÁN QUYẾT: revise
        """
        let found = ReviewAdapter.parseFindings(text, reviewId: 11)
        #expect(found.map(\.outOfScope) == [true, false])
        let again = try JSONDecoder().decode(ReviewFinding.self, from: JSONEncoder().encode(found[0]))
        #expect(again.outOfScope)
    }

    @Test func fromRoundTwoOnlyThatRoundsCodeMayRaiseNewPoints() {
        let recheck = RoundHistory.recheckInstruction([finding(10, 1, "A.swift")], since: "78477ce")
        #expect(recheck.contains("git diff 78477ce HEAD"))
        #expect(recheck.contains("NGOÀI phạm vi"))
        #expect(!RoundHistory.recheckInstruction([finding(10, 1, "A.swift")]).contains("git diff"))
    }

    /// Lingora #34: accepted on the last round's code alone; reading the whole ticket again found a severe point.
    @Test func beforeAcceptingTheReviewerReadsTheWholeTicketOnceAndOnlySevereOldPointsBlock() {
        let recheck = RoundHistory.recheckInstruction([finding(10, 1, "A.swift")], since: "78477ce")
        #expect(recheck.contains("nếu định accept, đọc lướt lại cả tệp diff của ticket một lần"))
        #expect(recheck.contains("Lỗi NẶNG ở mã vòng cũ"))
        #expect(recheck.contains("Ý vừa hoặc nhẹ ở mã vòng cũ thì ghi nhẹ"))
    }

    /// Lingora #34: «rust: TRƯỢT (exit 1)» for six rounds; the reviewer asked for the log five times and accepted anyway.
    @Test func aFailedVerifyCommandIsASeverePointUnlessTheLabsMachineBrokeIt() {
        let card = ResultCard(id: 1, projectId: "p", itemId: 1, diffStat: "1 file", patchPath: "/x", verifySummary: "rust: TRƯỢT (exit 1)", verdict: "not_offered", reasons: "Có lệnh kiểm trượt.", createdAt: "")
        let brief = ImprovementEngine.reviewInstruction(card: card, patch: "", comparisons: [], soul: false)
        #expect(brief.contains("Còn lệnh kiểm trượt thì không accept"))
        #expect(brief.contains("lỗi nằm ở máy của lab"))
    }

    /// Owner 09/12/2026: #30 and #20 went 4–7 rounds on one point, each fix opening an edge case next to the last one.
    @Test func aPointRaisedRoundAfterRoundIsCountedWarnedAndBoundedInTheReviewersBrief() {
        func linked(_ rid: Int64, _ i: Int, _ prev: String) -> ReviewFinding {
            var f = finding(rid, i, "Research.php:\(rid)")
            f.continues = prev
            return f
        }
        let chain = [finding(5, 1, "Research.php:5"), linked(18, 1, "5#1"), linked(19, 1, "18#1"), linked(20, 1, "19#1")]
        let fresh = finding(20, 2, "B.php")
        let all = chain + [fresh]
        #expect(chain.map { RoundHistory.chainLength($0, all: all) } == [1, 2, 3, 4])
        #expect(RoundHistory.chainLength(fresh, all: all) == 1)
        #expect(RoundHistory.chainWarning(chain[1], all: all) == nil)
        #expect(RoundHistory.chainWarning(chain[2], all: all)?.contains("3 vòng") == true)
        // A broken or looping link ends the count instead of hanging.
        var loopA = linked(30, 1, "31#1"); loopA.gist = "a"
        let loopB = linked(31, 1, "30#1")
        #expect(RoundHistory.chainLength(loopA, all: [loopA, loopB]) == 2)
        #expect(RoundHistory.chainLength(linked(40, 1, "99#9"), all: []) == 1)

        // The reviewer is told how long each chain is and sets its own stopping rule; the lab lowers nothing itself.
        let recheck = RoundHistory.recheckInstruction([chain[3], fresh], since: "abc", all: all)
        #expect(recheck.contains("- 20#1 [vừa] Ý chính số 1. (`Research.php:20`) — đã nêu qua 4 vòng review"))
        #expect(recheck.contains("- 20#2 [vừa] Ý chính số 2. (`B.php`)\n"))
        #expect(recheck.contains("tối đa 3 ý nặng hoặc vừa MỚI"))
        #expect(recheck.contains("không hội tụ"))
        #expect(recheck.contains("CẦN SẾP HOẶC LAB"))
    }

    @Test func whatIsLeftToTheOwnerOrTheLabIsNotAFinding() {
        let text = """
        1. [vừa] Ý CHÍNH: Bỏ từ trên điện thoại vẫn chấm được trên máy tính.
           PHẠM VI: trong
           NÊN: sửa
           KỊCH BẢN: Bấm «Bỏ từ này» trên điện thoại, rồi lật thẻ đó trên máy tính.
           Chi tiết: `server/src/http/mod.rs:255` không kiểm trạng thái.

        CẦN SẾP HOẶC LAB:
        - Đo bước 0 trên `main` bằng model thật, ba lần (`docs/plan.md:12`).
        - Chốt trần dữ liệu của bước.

        PHÁN QUYẾT: revise
        """
        let found = ReviewAdapter.parseFindings(text, reviewId: 1)
        #expect(found.count == 1)
        #expect(!found[0].text.contains("bước 0"))
        let card = ResultCard(id: 1, projectId: "p", itemId: 1, diffStat: "1 file", patchPath: "/x", verifySummary: "test: ĐẠT", verdict: "offer", reasons: "", createdAt: "")
        let brief = ImprovementEngine.reviewInstruction(card: card, patch: "", comparisons: [], soul: false)
        for rule in ["KỊCH BẢN:", "CẦN SẾP HOẶC LAB", "các vòng TRƯỚC của chính ticket này", "từ hai điều bất thường cùng lúc", "nặng hơn mức kế hoạch cần"] {
            #expect(brief.contains(rule), "\(rule)")
        }
        #expect(ImprovementEngine.reviewInstruction(card: card, patch: "", comparisons: [], soul: true)
            .contains("công tắc đang tắt"))
    }

    @Test func aRoundsCommitSaysTheTicketThePointsAndThePlannedGoal() {
        let card = "Đã đọc xong code.\n\n# Thẻ kế hoạch — Mục #26: chọn được cả cửa sổ khi đang chọn vùng\n\n## 1. Mục tiêu"
        #expect(RoundHistory.commitSubject(itemId: 26, sub: 2, title: "ko được", planCard: card, fixed: ["8#1", "8#2"])
                == "#26 vòng 3 (sửa 8#1, 8#2): Chọn được cả cửa sổ khi đang chọn vùng")
        #expect(RoundHistory.commitSubject(itemId: 26, sub: 0, title: "tiêu đề", planCard: "không có tiêu đề", fixed: [])
                == "#26 vòng 1: tiêu đề")
        // Both subject shapes are found when a round has no other record of where it ended.
        let log = [(commit: "bbb", subject: "#26 vòng 2 (sửa 7#1): X"), (commit: "aaa", subject: "Vòng 1: tiêu đề")]
        #expect(RoundHistory.spans(base: "base", subRound: 1, reports: [], reviews: [], head: nil, log: log).map(\.to) == ["aaa", "bbb"])
        #expect(!RoundHistory.isRoundSubject("#26 vòng 12: X", round: 0))
    }

    @Test func roundPatchesComeFromGit() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rh-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        func git(_ args: String...) throws -> String {
            let out = try ProcessRunner.run(executable: GitInspector.gitBinary()!, arguments: ["-C", dir] + args, timeoutSeconds: 15)
            return out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        _ = try git("init", "-q", "-b", "main")
        _ = try git("config", "user.email", "t@t"); _ = try git("config", "user.name", "t")
        try "a\n".write(toFile: dir + "/a.txt", atomically: true, encoding: .utf8)
        _ = try git("add", "-A"); _ = try git("commit", "-qm", "base")
        let base = try git("rev-parse", "--short", "HEAD")
        try "a\nb\n".write(toFile: dir + "/a.txt", atomically: true, encoding: .utf8)
        _ = try git("commit", "-qam", "Vòng 1: x")
        let r1 = try git("rev-parse", "--short", "HEAD")
        try "c\n".write(toFile: dir + "/c.txt", atomically: true, encoding: .utf8)
        _ = try git("add", "-A"); _ = try git("commit", "-qm", "Vòng 2: x")
        let r2 = try git("rev-parse", "--short", "HEAD")

        let log = RoundHistory.log(gitDir: dir, base: base, head: r2)
        let spans = RoundHistory.spans(base: base, subRound: 1, reports: [], reviews: [], head: r2, log: log)
        #expect(spans.map(\.to) == [r1, r2])
        let files = RoundHistory.ticketFiles(gitDir: dir, base: base, head: r2)
        #expect(files == ["a.txt", "c.txt"])
        let p1 = RoundHistory.patch(gitDir: dir, span: spans[0], files: files) ?? ""
        let p2 = RoundHistory.patch(gitDir: dir, span: spans[1], files: files) ?? ""
        #expect(p1.contains("+b") && !p1.contains("c.txt"))
        #expect(p2.contains("c.txt") && !p2.contains("a.txt"))
    }
}
