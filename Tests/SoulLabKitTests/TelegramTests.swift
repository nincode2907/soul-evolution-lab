import Foundation
import Testing
@testable import SoulLabKit

@Suite("Telegram: lệnh, nút bấm, tin báo ticket")
struct TelegramTests {
    static func item(_ id: Int64, _ state: ItemState) -> ImprovementItem {
        ImprovementItem(id: id, projectId: "p", slug: "x", title: "t", summary: "", kind: .fix, state: state, createdAt: "", updatedAt: "")
    }

    @Test func updatesAreReadFromRealShapes() {
        let msg: [String: Any] = ["update_id": 10, "message": ["message_id": 5, "from": ["id": 42], "chat": ["id": 42], "text": "/log 30",
                                                              "reply_to_message": ["message_id": 3]]]
        #expect(TelegramUpdate.parse(msg) == .message(updateId: 10, chatId: 42, fromId: 42, messageId: 5, text: "/log 30", replyTo: 3))
        let cb: [String: Any] = ["update_id": 11, "callback_query": ["id": "q1", "from": ["id": 42], "data": "plan:30",
                                                                     "message": ["message_id": 7, "chat": ["id": 42]]]]
        #expect(TelegramUpdate.parse(cb) == .callback(updateId: 11, queryId: "q1", chatId: 42, fromId: 42, messageId: 7, data: "plan:30"))
        #expect(TelegramUpdate.parse(["update_id": 12, "edited_message": [:]]) == .other(updateId: 12))
        #expect(TelegramUpdate.parse(["nothing": 1]) == nil)
    }

    @Test func commandsAreParsed() {
        #expect(TelegramCommand.parse("/status") == .status)
        #expect(TelegramCommand.parse("/status@MyLabBot") == .status)
        #expect(TelegramCommand.parse("/start") == .help)
        #expect(TelegramCommand.parse("/log") == .log(itemId: nil, lines: 25))
        #expect(TelegramCommand.parse("/log #30 50") == .log(itemId: 30, lines: 50))
        #expect(TelegramCommand.parse("/log 30 9999") == .log(itemId: 30, lines: 80))
        #expect(TelegramCommand.parse("/STOP") == .stop)
        #expect(TelegramCommand.parse("/rm -rf") == .unknown("rm"))
        #expect(TelegramCommand.parse("thêm test cho màn kanji") == nil)
        #expect(TelegramCommand.parse("/menu") == .projects)
        #expect(TelegramCommand.parse("/tickets") == .waiting)
        #expect(TelegramCommand.parse("/t #30") == .ticket(30))
        #expect(TelegramCommand.parse("/t") == .waiting)
        #expect(TelegramCommand.menu.allSatisfy { $0.command == $0.command.lowercased() && !$0.description.isEmpty })
    }

    @Test func buttonsRoundTripAndFitTelegramsLimit() {
        let actions: [TelegramAction] = [.permission(UUID(), .allow), .permission(UUID(), .similar), .permission(UUID(), .deny),
                                         .permission(UUID(), .full), .approvePlanAndCode(30), .nextRound(30), .mergeAsk(30),
                                         .mergeConfirm(9_999_999), .cancel, .projects, .waiting, .project("language-learn"),
                                         .project("a-b_c"), .ticket(30), .log(30), .planText(30), .reviewText(30),
                                         .planPrepare(31), .planRun(31), .packetText(31), .codeContinue(31), .reviewFull(31)]
        for a in actions {
            #expect(TelegramAction.parse(a.data) == a)
            #expect(a.data.utf8.count <= 64)
        }
        #expect(TelegramAction.parse("merge:abc") == nil)
        #expect(TelegramAction.parse("p:not-a-uuid:a") == nil)
    }

    @Test func onlyChangesIntoOwnerStatesAreNotifiedAndNothingAtLaunch() {
        let before = ItemWatch.snapshot([Self.item(1, .planning), Self.item(2, .working), Self.item(3, .working), Self.item(4, .resultReady)])
        let now = [Self.item(1, .planReady), Self.item(2, .resultReady), Self.item(3, .measuring), Self.item(4, .resultReady), Self.item(5, .failed)]
        let events = ItemWatch.changes(previous: before, items: now)
        #expect(events.map(\.item.id) == [1, 2])
        #expect(events.first?.from == .planning)
        #expect(ItemWatch.changes(previous: [:], items: now).isEmpty)
    }

    /// #31: «Vòng 2 xong» went out when the code ended, carrying round 1's review; round 2's review then said nothing.
    @Test func roundDoneWaitsForTheReviewOfThatRound() {
        var it = Self.item(31, .resultReady)
        it.subRound = 1
        let r1 = ReviewRecord(id: 26, projectId: "p", itemId: 31, subRound: 0, provider: "codex", model: "m", commit: "a", verdict: "revise", text: "", createdAt: "")
        let r2 = ReviewRecord(id: 27, projectId: "p", itemId: 31, subRound: 1, provider: "codex", model: "m", commit: "b", verdict: "revise", text: "", createdAt: "")
        // Only round 1's review: wait while the tests / review run, and during the grace before they look busy.
        #expect(ItemWatch.roundDone(item: it, reviews: [r1], pipelineBusy: true, waited: 120) == .wait)
        #expect(ItemWatch.roundDone(item: it, reviews: [r1], pipelineBusy: false, waited: 5) == .wait)
        // Round 2's review is in: send it.
        #expect(ItemWatch.roundDone(item: it, reviews: [r1, r2], pipelineBusy: true, waited: 5) == .withReview)
        // Nothing runs any more and no review came (skipped, waiting for approval): say so instead of waiting forever.
        #expect(ItemWatch.roundDone(item: it, reviews: [r1], pipelineBusy: false, waited: 60) == .withoutReview)
        #expect(ItemWatch.roundDone(item: it, reviews: [r1], pipelineBusy: true, waited: ItemWatch.reviewMaxWait) == .withoutReview)
        // The ticket moved on (another round started, merged…): its own message covers it.
        it.state = .working
        #expect(ItemWatch.roundDone(item: it, reviews: [r1], pipelineBusy: false, waited: 60) == .drop)
    }

    @Test func codeDoneIsOneShortNoteWithWhatRunsNext() {
        let stat = " web/src/screens/Quick.svelte | 129 ++++++\n 53 files changed, 8975 insertions(+), 245 deletions(-)"
        #expect(TelegramText.diffShort(stat) == "53 file +8975/−245")
        #expect(TelegramText.diffShort(" 1 file changed, 3 insertions(+)") == "1 file +3/−0")
        #expect(TelegramText.diffShort("(không có thay đổi)") == nil)
        let html = TelegramText.codeDone(title: "#31 · Lingora", round: "Vòng 2", coder: "Claude · claude-opus-5-5", minutes: 35,
                                         diffStat: stat, cost: 4.16, next: "Đang chạy test rồi review bằng gpt-6.2-sol. Xong sẽ báo kèm nút duyệt.")
        #expect(html.hasPrefix("⚙️ #31 · Lingora\nClaude · claude-opus-5-5 code xong vòng 2 (35 phút · nhánh: 53 file +8975/−245 · $4.16)"))
        #expect(html.hasSuffix("review bằng gpt-6.2-sol. Xong sẽ báo kèm nút duyệt."))
        #expect(TelegramText.codeDone(title: "t", round: "Vòng 1", coder: "AI", minutes: nil, diffStat: nil, cost: nil, next: "x") == "⚙️ t\nAI code xong vòng 1\nx")
    }

    @Test func projectMenuPutsOwnerWorkFirstAndHidesFinishedTickets() {
        let items = [Self.item(1, .draft), Self.item(2, .merged), Self.item(3, .working), Self.item(4, .resultReady),
                     Self.item(5, .failed), Self.item(6, .planReady), Self.item(7, .discarded)]
        #expect(TelegramMenu.openTickets(items).map(\.id) == [6, 4, 3, 5, 1])
        #expect(TelegramMenu.ticketTitle(Self.item(30, .resultReady)) == "🟡 #30 t")
        #expect(TelegramMenu.fitsButton(projectId: "language-learn"))
        #expect(!TelegramMenu.fitsButton(projectId: String(repeating: "x", count: 70)))
        #expect(!TelegramMenu.fitsButton(projectId: "a:b"))
    }

    /// The review of #30 vòng 3 (08/12/2026) that was hard to read on the phone.
    static let review = """
    CHẤM Ý CŨ:

    - 14#1: đã sửa — Đã có tệp khóa phụ thuộc và Docker dùng `npm ci` (`web/package-lock.json:4`, `Dockerfile:23`).
    - 14#2: sửa một phần — Kho N5 trống được thử nạp lại (`server/src/content/import.rs:142`).
    - 14#3: đã sửa — Script tải KANJIDIC2 bản `all`.
    - 14#4: sửa một phần — Lần nạp mới loại dòng lệch cặp chữ–âm (`server/src/content/mod.rs:398`).
    - 14#8: chưa sửa — **Thiếu test** cho bộ nạp.
    """

    @Test func reviewsAreShortenedAndReadableOnAPhone() {
        #expect(TelegramText.tally(Self.review) == (fixed: 2, partial: 2, notFixed: 1))
        #expect(TelegramText.verdict("revise") == "🟡 cần sửa tiếp")
        #expect(TelegramText.verdict("accept") == "✅ đạt")
        let r = TelegramText.readable(Self.review)
        #expect(r.contains("<b>CHẤM Ý CŨ:</b>"))
        #expect(r.contains("✅ 14#1: đã sửa"))
        #expect(r.contains("🟡 14#2: sửa một phần"))
        #expect(r.contains("🔴 14#8: chưa sửa"))
        #expect(r.contains("<code>server/src/content/mod.rs:398</code>"))   // not a link to «mod.rs»
        #expect(r.contains("<b>Thiếu test</b>"))
        #expect(!r.contains("`"))
        #expect(TelegramText.readable("a < b `x<y>`") == "a &lt; b <code>x&lt;y&gt;</code>")
    }

    @Test func eachStateOffersOnlyItsQuickMoves() {
        func moves(_ s: ItemState, accepted: Bool = false, offered: Bool = false) -> [TelegramAction] {
            TelegramMenu.actions(for: 31, state: s, reviewAccepted: accepted, resultOffered: offered).flatMap { $0.map(\.1) }
        }
        #expect(moves(.draft) == [.planPrepare(31)])
        #expect(moves(.planReady) == [.approvePlanAndCode(31), .planPrepare(31)])
        #expect(moves(.planApproved) == [.codeContinue(31)])
        #expect(moves(.resultReady) == [.nextRound(31)])
        #expect(moves(.resultReady, accepted: true) == [.nextRound(31)])            // no merge without a result that can be merged
        #expect(moves(.resultReady, accepted: true, offered: true) == [.nextRound(31), .mergeAsk(31)])
        #expect(moves(.failed) == [.codeContinue(31), .planPrepare(31)])
        for s in [ItemState.planning, .working, .measuring, .merged, .discarded, .cancelled, .pausedLimit] { #expect(moves(s).isEmpty) }
        #expect(TelegramMenu.need(.resultReady) == "duyệt kết quả")
    }

    /// Lingora #34 round 6: «✅ review ưng», no Merge button, no word why. The owner wrote «merge vào main» as a note instead.
    @Test func anAcceptedRoundThatCannotBeMergedSaysWhy() {
        func card(_ summary: String, _ verdict: String, _ reasons: String = "") -> ResultCard {
            ResultCard(id: 1, projectId: "language-learn", itemId: 34, diffStat: "1 file", patchPath: "/x", verifySummary: summary,
                       verdict: verdict, reasons: reasons, createdAt: "")
        }
        let failed = card("lab commit 3 file của vòng 6 → 8cbc4e8\nrust: TRƯỢT (exit 1) · log đủ: /a.log\n```\nDiff in /src/a.rs\n```\nweb: ĐẠT", "not_offered", "Có lệnh kiểm trượt.")
        let text = TelegramMenu.mergeBlocked(reviewAllows: true, card: failed)
        #expect(text?.contains("Chưa merge được</b>: lệnh kiểm trượt (rust).") == true)
        #expect(TelegramMenu.mergeBlocked(reviewAllows: true, card: card("x", "not_offered", "Chạm đường dẫn cấm: a/b"))?.contains("Chạm đường dẫn cấm: a/b") == true)
        #expect(TelegramMenu.mergeBlocked(reviewAllows: false, card: failed) == nil)      // review not done: its points say what to do
        #expect(TelegramMenu.mergeBlocked(reviewAllows: true, card: card("rust: ĐẠT", "offer")) == nil)
        #expect(TelegramMenu.mergeBlocked(reviewAllows: true, card: nil) == nil)
    }

    /// #31 (09/12/2026): the plan was coded with opus, «Làm vòng sau» from the phone ran sonnet. The buttons now say which model.
    @Test func codeButtonsNameTheirModelAndPointsHaveTheirOwnButton() {
        let rows = TelegramMenu.actions(for: 31, state: .resultReady, reviewAccepted: false, resultOffered: false, coder: "claude-opus-5-5", points: 9)
        #expect(rows.map { $0.map(\.0) } == [["🔁 Làm vòng sau · opus-5-5"], ["📋 Các ý (9) · bác/giữ"]])
        #expect(rows.flatMap { $0.map(\.1) } == [.nextRound(31), .points(31)])
        #expect(TelegramMenu.actions(for: 31, state: .planReady, reviewAccepted: false, resultOffered: false, coder: "gpt-6.2-sol")[0][0].0 == "✅ Duyệt & code · gpt-6.2-sol")
        for a in [TelegramAction.points(31), .point(itemId: 31, reviewId: 165, index: 3, reject: true), .point(itemId: 31, reviewId: 165, index: 12, reject: false)] {
            #expect(TelegramAction.parse(a.data) == a)
            #expect(a.data.utf8.count <= 64)
        }
    }

    @Test func longTextsGoInPagesCutBetweenParagraphsNeverInsideCode() {
        let para = (1...12).map { "Đoạn \($0): " + String(repeating: "chữ ", count: 60) }.joined(separator: "\n\n")
        let pages = TelegramText.pages(para, size: 1000)
        #expect(pages.count > 2)
        #expect(pages.allSatisfy { $0.count <= 1000 })
        #expect(pages.joined(separator: "\n\n").replacingOccurrences(of: "\n", with: "") == para.replacingOccurrences(of: "\n", with: ""))
        #expect(pages.allSatisfy { $0.hasPrefix("Đoạn") })            // each page starts with a paragraph, not mid-way
        // A code block cut in two is closed and opened again.
        let code = "Mở đầu\n```\n" + (1...80).map { "let x\($0) = \($0)" }.joined(separator: "\n") + "\n```\nHết"
        let cut = TelegramText.pages(code, size: 600)
        #expect(cut.count > 1)
        for page in cut { #expect(page.components(separatedBy: "\n").filter { $0.hasPrefix("```") }.count % 2 == 0) }
        #expect(TelegramText.readable(cut[1], max: .max).hasPrefix("<pre>"))
        #expect(TelegramText.pages("ngắn") == ["ngắn"])
        for a in [TelegramAction.page(.plan, 31, 2), .page(.review, 31, 14), .page(.packet, 9, 1)] { #expect(TelegramAction.parse(a.data) == a) }
        #expect(TelegramCommand.parse("/tiep") == .more)
        #expect(TelegramCommand.parse("xem tiếp") == .more)
    }

    @Test func markdownReadsWellOnAPhone() {
        let md = """
        # Kế hoạch
        Mục tiêu *rõ ràng*, xem [tài liệu](https://example.com/a?b=1&c=2).
        ## Bước làm
        1. Sửa `src/a.rs` cho **đúng**
          - kiểm `x_y_z`
        | File | Việc |
        |---|---|
        | a.rs | sửa |
        ---
        > Lưu ý: chạy test
        ```swift
        let a = b < c
        ```
        """
        let r = TelegramText.readable(md)
        #expect(r.hasPrefix("▍<b>Kế hoạch</b>"))
        #expect(r.contains("Mục tiêu <i>rõ ràng</i>"))
        #expect(r.contains("<a href=\"https://example.com/a?b=1&amp;c=2\">tài liệu</a>"))
        #expect(r.contains("\n\n▍<b>Bước làm</b>"))
        #expect(r.contains("<b>1.</b> Sửa <code>src/a.rs</code> cho <b>đúng</b>"))
        #expect(r.contains("    ◦ kiểm <code>x_y_z</code>"))
        #expect(r.contains("▫️ File · Việc\n▫️ a.rs · sửa"))
        #expect(!r.contains("|---|"))
        #expect(r.contains("──────────"))
        #expect(r.contains("▎<i>Lưu ý: chạy test</i>"))
        #expect(r.contains("<pre>let a = b &lt; c</pre>"))
        #expect(!r.contains("```"))
    }

    @Test func theModelCanBeChosenFromThePhone() {
        for a in [TelegramAction.coder(31), .setCoder(31, provider: "claude", model: "claude-opus-5-5"),
                  .setCoder(7, provider: "agy", model: "gemini-3:pro"), .setEffort(31, "high")] {
            #expect(TelegramAction.parse(a.data) == a)
            #expect(a.data.utf8.count <= 64)
        }
        #expect(TelegramAction.parse("mds:31:claude:") == nil)
    }

    @Test func pointDecisionsReadTheWayTheOwnerTypes() {
        #expect(PointDecision.parse("3") == PointDecision(indexes: [3], reject: true))
        #expect(PointDecision.parse("3 5 đã có test riêng") == PointDecision(indexes: [3, 5], reject: true, reason: "đã có test riêng"))
        #expect(PointDecision.parse("bác 2,4: ngoài phạm vi") == PointDecision(indexes: [2, 4], reject: true, reason: "ngoài phạm vi"))
        #expect(PointDecision.parse("Bỏ #7 và 8") == PointDecision(indexes: [7, 8], reject: true))
        #expect(PointDecision.parse("giữ 3") == PointDecision(indexes: [3], reject: false))
        #expect(PointDecision.parse("mở lại 3, 4") == PointDecision(indexes: [3, 4], reject: false))
        #expect(PointDecision.parse("làm tiếp đi") == nil)          // a note for the next step, not a decision
        #expect(PointDecision.parse("bot 3") == nil)
        #expect(TelegramCommand.parse("/bac 31 3 5 lý do") == .points(itemId: 31, PointDecision(indexes: [3, 5], reject: true, reason: "lý do")))
        #expect(TelegramCommand.parse("/giu #31 3") == .points(itemId: 31, PointDecision(indexes: [3], reject: false)))
        #expect(TelegramCommand.parse("/bac 31") == .unknown("bac"))
    }

    @Test func pointsScreenNumbersEveryPointWithTheOwnersDecision() {
        let review = ReviewRecord(id: 165, projectId: "p", itemId: 31, subRound: 4, provider: "codex", model: "gpt-6.2-sol", commit: "c", verdict: "revise", text: "", createdAt: "")
        var a = ReviewFinding(reviewId: 165, index: 1, severity: .major, location: "src/a.rs:10", text: "Thiếu kiểm tra lỗi.")
        a.gist = "Thiếu kiểm tra lỗi khi gọi codex-server."
        var b = ReviewFinding(reviewId: 165, index: 2, severity: .minor, location: "", text: "Tên biến khó đọc.")
        b.disposition = .rejected
        b.reason = "để sau"
        var c = ReviewFinding(reviewId: 165, index: 3, severity: .medium, location: "", text: "Thiếu test.")
        c.disposition = .fixed
        let other = ReviewFinding(reviewId: 160, index: 1, severity: .major, location: "", text: "Ý vòng cũ.")
        let html = ReviewDigest.points(itemId: 31, review: review, reviews: [review], findings: [a, b, c, other])
        #expect(html.contains("ý review vòng 5</b> · gpt-6.2-sol"))
        #expect(html.contains("1 cần sửa · 1 sếp bác · 1 đã sửa"))
        #expect(html.contains("<b>1.</b> 🔴 <b>NẶNG</b> Thiếu kiểm tra lỗi khi gọi codex-server."))
        #expect(html.contains("<code>src/a.rs:10</code>"))
        #expect(html.contains("✋ sếp bác: để sau"))
        #expect(html.contains("☑️ đã sửa"))
        #expect(!html.contains("Ý vòng cũ"))
    }

    /// #30 after vòng 3 (08/12/2026): what the «SẾP CẦN QUYẾT» box showed, now on the phone.
    @Test func reviewDigestShowsRoundsThenOpenPointsWithWeight() {
        func review(_ id: Int64, _ sub: Int, _ verdict: String, _ text: String = "") -> ReviewRecord {
            ReviewRecord(id: id, projectId: "p", itemId: 30, subRound: sub, provider: "codex", model: "gpt-6.2-sol", commit: "c", verdict: verdict, text: text, createdAt: "")
        }
        let reviews = [review(1, 0, "revise"),
                       review(2, 1, "revise", "- 14#1: đã sửa\n- 14#2: sửa một phần\n- 14#3: đã sửa"),
                       review(3, 2, "revise", "- 15#1: đã sửa\n- 15#2: sửa một phần\n- 15#3: đã sửa\n- 15#4: chưa sửa\n- 15#5: đã sửa")]
        func finding(_ r: Int64, _ i: Int, _ sev: ReviewFinding.Severity, gist: String = "", continues: String = "") -> ReviewFinding {
            var f = ReviewFinding(reviewId: r, index: i, severity: sev, location: "", text: "Chi tiết dài \(i)")
            f.gist = gist; f.continues = continues
            return f
        }
        let findings = (1...9).map { finding(1, $0, .medium) } + (1...5).map { finding(2, $0, .minor) } + [
            finding(3, 1, .medium, gist: "Tải dở danh sách N5 có thể ẩn nhầm từ đang học."),
            finding(3, 2, .medium, gist: "Thứ tự học dùng tần suất chữ Hán.", continues: "2#4"),
            finding(3, 3, .minor, gist: "Kho cũ thiếu tệp `VERSIONS.txt` vẫn hiện từ nạp sai.", continues: "2#2"),
        ]
        let d = ReviewDigest.render(reviews: reviews, findings: findings)
        #expect(d.contains("<b>Vòng 1</b> → 🟡 chưa ưng · 9 ý"))
        #expect(d.contains("<b>Vòng 2</b> → 🟡 chưa ưng · 5 ý · sửa 2/9 (1 một phần)"))
        #expect(d.contains("<b>Vòng 3</b> → 🟡 chưa ưng · 3 ý · sửa 3/5 (1 một phần)"))
        #expect(d.contains("<b>3 ý cần sửa</b>"))
        #expect(d.contains("🟠 <b>VỪA</b> Tải dở danh sách N5"))
        #expect(d.contains("↳ ý mới"))
        #expect(d.contains("↳ nối tiếp ý 4 vòng 2"))
        #expect(d.contains("⚪️ <b>NHẸ</b> Kho cũ thiếu tệp <code>VERSIONS.txt</code>"))
        #expect(d.contains("Duyệt thì vòng 4 sửa theo các ý này"))
        #expect(!d.contains("Chi tiết dài"))
        #expect(ReviewDigest.render(reviews: [], findings: []) == "Chưa có review.")
    }

    /// #30 after vòng 3 (08/12/2026): the reviewer was «chưa ưng», the owner skipped all 3 points, and «Duyệt xong» stayed
    /// locked although the engine's review gate let it through. Skipping every point now lets the owner merge.
    @Test func ownerMayMergeWhenEveryPointOfARevisedReviewIsSkipped() {
        func review(_ verdict: String) -> ReviewRecord {
            ReviewRecord(id: 3, projectId: "p", itemId: 30, subRound: 2, provider: "codex", model: "gpt-6.2-sol", commit: "c", verdict: verdict, text: "", createdAt: "")
        }
        func finding(_ i: Int, _ d: ReviewFinding.Disposition) -> ReviewFinding {
            var f = ReviewFinding(reviewId: 3, index: i, severity: .medium, location: "", text: "ý \(i)")
            f.disposition = d
            return f
        }
        let skipped = [finding(1, .rejected), finding(2, .rejected), finding(3, .rejected)]
        #expect(OwnerMergeReview.evaluate(review: review("revise"), findings: skipped) == .ownerDecidedAll)
        #expect(OwnerMergeReview.evaluate(review: review("revise"), findings: [finding(1, .fixed), finding(2, .rejected)]) == .ownerDecidedAll)
        #expect(OwnerMergeReview.evaluate(review: review("accept"), findings: [finding(1, .open)]) == .accepted)

        // A point the owner kept («Sửa») is for the next round; a «reject», an unreadable verdict, or no point at all still blocks.
        #expect(!OwnerMergeReview.evaluate(review: review("revise"), findings: [finding(1, .open), finding(2, .rejected)]).allowed)
        #expect(!OwnerMergeReview.evaluate(review: review("reject"), findings: skipped).allowed)
        #expect(!OwnerMergeReview.evaluate(review: review("unknown"), findings: skipped).allowed)
        #expect(!OwnerMergeReview.evaluate(review: review("revise"), findings: []).allowed)
        #expect(!OwnerMergeReview.evaluate(review: nil, findings: []).allowed)
        // Points of an older review do not count.
        var old = finding(1, .rejected); old.reviewId = 2
        #expect(!OwnerMergeReview.evaluate(review: review("revise"), findings: [old]).allowed)

        let d = ReviewDigest.render(reviews: [review("revise")], findings: skipped)
        #expect(d.contains("Sếp đã bỏ qua mọi ý"))
        #expect(!d.contains("Duyệt thì vòng"))
    }

    @Test func keysUnderTheMessageBoxAreCommands() {
        for row in TelegramCommand.keys {
            for key in row { #expect(TelegramCommand.parse(key) != nil, "\(key)") }
        }
        #expect(TelegramCommand.parse("📂 Dự án") == .projects)
        #expect(TelegramCommand.parse("🟡 Chờ sếp") == .waiting)
    }

    @Test func textIsSafeForHTMLAndShortEnough() {
        #expect(TelegramText.html("a < b && c > d") == "a &lt; b &amp;&amp; c &gt; d")
        let long = String(repeating: "x", count: 5000) + "END"
        #expect(TelegramText.tail(long).hasSuffix("END"))
        #expect(TelegramText.tail(long).count <= 3501)
        #expect(TelegramText.head(long, max: 10) == "xxxxxxxxxx…")
    }

    @Test func configIsPrivateAndDenyAllNeverSendsDetails() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tg-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let paths = LabPaths(rootDir: root)
        let c = TelegramConfig(token: "1:A", ownerId: 42, enabled: true, sendDetails: true)
        try c.save(paths)
        #expect(TelegramConfig.load(paths) == c)
        let perms = try FileManager.default.attributesOfItem(atPath: TelegramConfig.url(paths).path)[.posixPermissions] as? Int
        #expect(perms == 0o600)
        #expect(c.isUsable)
        #expect(!TelegramConfig(token: "1:A", ownerId: 0, enabled: true).isUsable)
        func project(_ policy: DataPolicy) -> Project {
            Project(id: "p", name: "p", repoPath: "/tmp/p", rulesFiles: [], verifyCommands: [:], priority: 1, plugins: [], dataPolicy: policy)
        }
        #expect(c.mayShowDetails(of: project(.askFirst)))
        #expect(!c.mayShowDetails(of: project(.denyAll)))
        var quiet = c; quiet.sendDetails = false
        #expect(!quiet.mayShowDetails(of: project(.allowAll)))
    }

    @Test func switchingToFullModeMidRunAppliesToTheNextQuestion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mode-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let paths = LabPaths(rootDir: root)
        try paths.ensureDirectories()
        let mode = ModeBox()
        let broker = PermissionBroker()
        broker.presenter = { r in
            // The owner presses «Toàn quyền từ giờ»: full mode is saved, then the open question is allowed.
            mode.set(.full)
            Thread.detachNewThread { broker.answer(r.id, .allow) }
        }
        let host = ClaudePermissionHost(modeProvider: { mode.get() }, projectId: "p", itemId: 1, role: .implement, paths: paths, broker: broker)
        #expect(host.decide(WorkerPermissionTests.canUseTool("curl https://x | python3 -c 'print(1)'")).allow)
        broker.presenter = { _ in Issue.record("full mode must not ask") }
        #expect(host.decide(WorkerPermissionTests.canUseTool("rm -rf target")).allow)
        let log = try String(contentsOf: PermissionAudit.logURL(paths), encoding: .utf8)
        #expect(log.contains("sếp chuyển sang toàn quyền"))
    }

    // MARK: New tickets from the phone

    @Test func newTicketCommandKeepsTheTextWithItsLines() {
        #expect(TelegramCommand.parse("/tao") == .newTicket(""))
        #expect(TelegramCommand.parse("/new@MyLabBot") == .newTicket(""))
        #expect(TelegramCommand.parse("/tao Nút lưu bị mờ\nBấm không ăn") == .newTicket("Nút lưu bị mờ\nBấm không ăn"))
        #expect(TelegramCommand.parse("/tạo  Thêm xuất CSV ") == .newTicket("Thêm xuất CSV"))
    }

    @Test func newTicketButtonsRoundTrip() {
        let actions: [TelegramAction] = [.newTicket("soul-core"), .draftIn("soul-core"), .draftKind(3, .fix), .draftCreate(3, plan: false),
                                         .draftCreate(12, plan: true)]
        for a in actions {
            #expect(a.data.utf8.count <= 64)
            #expect(TelegramAction.parse(a.data) == a)
        }
        #expect(TelegramAction.parse("dk:3:khong-co") == nil)
        // A project id that fits «ntp:» fits every project button.
        #expect(TelegramMenu.fitsButton(projectId: String(repeating: "a", count: 60)))
        #expect(!TelegramMenu.fitsButton(projectId: String(repeating: "a", count: 61)))
    }

    @Test func draftTakesTitleFromTheFirstLineAndGuessesTheKind() throws {
        let d = try #require(TicketDraft.parse("  Lỗi: bấm Merge thì app treo\nXảy ra khi đang chạy test.\nLog ở máy.", projectId: "p"))
        #expect(d.title == "Lỗi: bấm Merge thì app treo")
        #expect(d.summary == "Xảy ra khi đang chạy test.\nLog ở máy.")
        #expect(d.kind == .fix)

        let one = try #require(TicketDraft.parse("Thêm nút xuất CSV cho bảng chi phí", projectId: "p"))
        #expect(one.summary == one.title)
        #expect(one.kind == .capability)
        #expect(TicketDraft.parse("Viết tài liệu cài đặt", projectId: "p")?.kind == .doc)
        #expect(TicketDraft.parse("Cập nhật README", projectId: "p")?.kind == .doc)
        // A guess only (marks folded, «lời» reads as «lỗi»): the draft shows the kind as buttons to change before «✅ Tạo».
        #expect(TicketDraft.guessKind("app crash khi mở") == .fix)
        #expect(TicketDraft.parse("   \n  ", projectId: "p") == nil)

        let long = String(repeating: "chữ ", count: 60)
        let cut = try #require(TicketDraft.parse(long, projectId: "p"))
        #expect(cut.title.count <= TicketDraft.maxTitle + 1)
        #expect(cut.title.hasSuffix("…"))
        #expect(cut.summary == long.trimmingCharacters(in: .whitespaces))
    }
}

final class ModeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var mode: WorkerPermissionMode = .ask
    func get() -> WorkerPermissionMode { lock.lock(); defer { lock.unlock() }; return mode }
    func set(_ m: WorkerPermissionMode) { lock.lock(); mode = m; lock.unlock() }
}
