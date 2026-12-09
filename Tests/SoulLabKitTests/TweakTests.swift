import Foundation
import Testing
@testable import SoulLabKit

@Suite("Sửa My Lab: regions, lanes, context, flags, preview guard, panels, picture diff, workspace")
struct TweakTests {
    static func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tweak-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func anchorPathComesFromTheCompilerPath() {
        #expect(EditAnchor.sourceRelative("/Users/x/repo/Sources/SoulEvolutionLab/Views/HomeView.swift") == "SoulEvolutionLab/Views/HomeView.swift")
        let a = EditAnchor(id: "h", title: "h", file: EditAnchor.sourceRelative("/r/Sources/SoulEvolutionLab/Views/HomeView.swift"), line: 3)
        #expect(a.repoRelativePath == "Sources/SoulEvolutionLab/Views/HomeView.swift")
    }

    static func anchor(_ id: String, file: String = "SoulEvolutionLab/Views/HomeView.swift", line: Int = 10) -> EditAnchor {
        EditAnchor(id: id, title: id, file: file, line: line, screen: "home")
    }

    // MARK: Lanes and scope

    @Test func panelRegionGoesConfig() {
        let lane = TweakContext.suggestLane(kind: .change, items: [TweakItem(anchor: Self.anchor("slot.overview"), text: "thêm số container")])
        #expect(lane.lane == .config)
    }

    @Test func oneRegionGoesQuick() {
        let lane = TweakContext.suggestLane(kind: .change, items: [TweakItem(anchor: Self.anchor("home.projectCard"), text: "thẻ to hơn")])
        #expect(lane.lane == .quick)
    }

    @Test func logicWordsAndNoRegionGoFull() {
        #expect(TweakContext.suggestLane(kind: .change, items: [TweakItem(anchor: Self.anchor("home.card"), text: "đổi logic chấm điểm")]).lane == .full)
        #expect(TweakContext.suggestLane(kind: .change, items: [TweakItem(anchor: nil, text: "đẹp hơn")]).lane == .full)
    }

    @Test func protectedRegionGoesFull() {
        let a = Self.anchor("x", file: "SoulLabKit/ImprovementEngine.swift")
        #expect(TweakContext.suggestLane(kind: .change, items: [TweakItem(anchor: a, text: "nhỏ")]).lane == .full)
    }

    @Test func wholeWindowIsKnownById() {
        #expect(Self.anchor(EditAnchor.wholeWindowId, file: "SoulEvolutionLab/Views/ContentView.swift").isWholeWindow)
        #expect(EditAnchor.wholeWindowId == "window")
        #expect(!Self.anchor("topbar").isWholeWindow)
        #expect(!Self.anchor("window.title").isWholeWindow)
    }

    @Test func wholeWindowGoesFull() {
        let w = Self.anchor(EditAnchor.wholeWindowId, file: "SoulEvolutionLab/Views/ContentView.swift")
        let alone = TweakContext.suggestLane(kind: .change, items: [TweakItem(anchor: w, text: "sáng hơn")])
        #expect(alone.lane == .full)
        #expect(alone.reason.contains("Cả cửa sổ"))
        // Together with an ordinary region, the whole window still needs a plan.
        let mixed = [TweakItem(anchor: Self.anchor("home.card"), text: "nhỏ"), TweakItem(anchor: w, text: "nhỏ")]
        #expect(TweakContext.suggestLane(kind: .change, items: mixed).lane == .full)
        // Together with a project slot, the whole window must not fall into the config-only lane.
        let withSlot = [TweakItem(anchor: Self.anchor("slot.overview"), text: "thêm số container"), TweakItem(anchor: w, text: "sáng hơn")]
        let slotLane = TweakContext.suggestLane(kind: .change, items: withSlot)
        #expect(slotLane.lane == .full)
        #expect(slotLane.reason.contains("Cả cửa sổ"))
    }

    @Test func bugGoesQuickWithoutRegion() {
        #expect(TweakContext.suggestLane(kind: .bug, items: [TweakItem(anchor: nil, text: "")]).lane == .quick)
    }

    @Test func manyFilesGoFull() {
        let items = (1...4).map { TweakItem(anchor: Self.anchor("a\($0)", file: "SoulEvolutionLab/Views/V\($0).swift"), text: "nhỏ") }
        #expect(TweakContext.suggestLane(kind: .change, items: items).lane == .full)
    }

    @Test func scopeSplitsOutOfRegionAndProtectedFiles() {
        var req = TweakRequest(id: 3, kind: .change, lane: .quick, laneReason: "", items: [TweakItem(anchor: Self.anchor("home.card"), text: "x")], projectId: "p")
        let changed = ["Sources/SoulEvolutionLab/Views/HomeView.swift", "Sources/SoulEvolutionLab/LabStore.swift", "Sources/SoulLabKit/LabDatabase.swift",
                       "Sources/SoulEvolutionLab/Tweak/TweakCenter.swift"]
        let s = TweakContext.scope(changed: changed, request: req)
        #expect(s.outOfScope == ["Sources/SoulEvolutionLab/LabStore.swift"])
        #expect(s.protected == ["Sources/SoulLabKit/LabDatabase.swift", "Sources/SoulEvolutionLab/Tweak/TweakCenter.swift"])
        req.extraAllowed = ["Sources/SoulEvolutionLab/LabStore.swift"]
        #expect(TweakContext.scope(changed: changed, request: req).outOfScope.isEmpty)
        let bug = TweakRequest(id: 4, kind: .bug, lane: .quick, laneReason: "", items: [], projectId: "p")
        #expect(TweakContext.scope(changed: ["Sources/SoulLabKit/Portfolio.swift", "Tests/SoulLabKitTests/X.swift"], request: bug).outOfScope.isEmpty)
    }

    // MARK: Source of a region

    static let viewSource = """
    import SwiftUI

    struct HomeView: View {
        @EnvironmentObject var store: LabStore
        var body: some View {
            VStack {
                header.editable("home.header", "Đầu trang")
                Text(store.selectedProjectId)
            }
        }

        private var header: some View {
            Text("Nhà").padding(store.eco.portfolio.isEmpty ? 4 : 8)
        }
    }

    struct Other: View {
        var body: some View { Text("x") }
    }
    """

    @Test func snippetIsTheEnclosingView() {
        let s = TweakContext.snippet(source: Self.viewSource, path: "V.swift", line: 7)
        #expect(s.declName == "HomeView")
        #expect(s.startLine == 3)
        #expect(s.endLine == 15)
        #expect(s.code.contains("private var header"))
        #expect(!s.code.contains("struct Other"))
    }

    @Test func longViewIsCutAroundTheRegion() {
        var lines = ["struct Big: View {", "    let a = 1", "    var body: some View {"]
        lines += (0..<600).map { "        Text(\"\($0)\")" }
        lines += ["    }", "}"]
        let s = TweakContext.snippet(source: lines.joined(separator: "\n"), path: "Big.swift", line: 400, maxLines: 200, window: 20)
        #expect(s.code.contains("let a = 1"))
        #expect(s.code.contains("Text(\"396\")"))
        #expect(!s.code.contains("Text(\"100\")"))
        #expect(s.code.contains("…"))
        #expect(s.truncated)
    }

    @Test func calledSectionIsPulledIn() {
        let m = TweakContext.memberSnippets(source: Self.viewSource, path: "V.swift", line: 7)
        #expect(m.map(\.declName) == ["header"])
        #expect(m.first?.code.contains("Text(\"Nhà\")") == true)
    }

    @Test func storeMembersAndTheirDeclarations() {
        let members = TweakContext.storeMembers(in: Self.viewSource)
        #expect(members.contains("selectedProjectId"))
        #expect(members.contains("portfolio"))
        let store = """
        final class LabStore {
            @Published var selectedProjectId: String = "soulcore"
            @Published private(set) var portfolio: [Int] = []
        }
        """
        let d = TweakContext.declarations(of: members, in: [("Sources/LabStore.swift", store)])
        #expect(d.contains { $0.contains("LabStore.swift:2") && $0.contains("selectedProjectId") })
        #expect(d.contains { $0.contains("portfolio") })
    }

    @Test func themeVocabularyListsPaletteAndModifiers() {
        let theme = """
        enum LiquidPalette {
            static let accentBlue = Color.blue
            static func textMuted(_ s: ColorScheme) -> Color { .gray }
        }
        extension View {
            func liquidGlassCard(cornerRadius: CGFloat = 14) -> some View { self }
        }
        """
        let v = TweakContext.themeVocabulary(sources: [theme])
        #expect(v.contains("accentBlue"))
        #expect(v.contains("textMuted"))
        #expect(v.contains("liquidGlassCard"))
    }

    @Test func briefCarriesRegionRulesHistoryAndFlag() throws {
        let repo = Self.tempDir()
        let views = repo.appendingPathComponent("Sources/SoulEvolutionLab/Views")
        try FileManager.default.createDirectory(at: views, withIntermediateDirectories: true)
        try Self.viewSource.write(to: views.appendingPathComponent("HomeView.swift"), atomically: true, encoding: .utf8)
        let a = Self.anchor("home.header", line: 7)
        let req = TweakRequest(id: 12, kind: .change, lane: .quick, laneReason: "", items: [TweakItem(anchor: a, text: "chữ to hơn")], projectId: "p")
        var past = TweakRequest(id: 5, kind: .change, lane: .quick, laneReason: "", items: [TweakItem(anchor: a, text: "màu đỏ")], projectId: "p")
        past.state = .rejected
        past.rejectReason = "không dùng màu đỏ"
        let brief = TweakContext.quickBrief(req, .init(repoPath: repo.path, rules: [OwnerRule(text: "giữ tiếng Việt")], history: [past]))
        #expect(brief.contains("chữ to hơn"))
        #expect(brief.contains("struct HomeView"))
        // The whole view fits: the called section is already in it, not repeated.
        #expect(!brief.contains("gọi tới"))
        #expect(brief.contains("giữ tiếng Việt"))
        #expect(brief.contains("không dùng màu đỏ"))
        #expect(brief.contains("TweakFlags.pick(\"t12\""))
        #expect(brief.contains("HomeView → Sources/SoulEvolutionLab/Views/HomeView.swift:3"))

        var cleanup = req
        cleanup.cleanupOf = 9
        let c = TweakContext.quickBrief(cleanup, .init(repoPath: repo.path, rules: [], history: []))
        #expect(c.contains("Dọn cờ"))
        #expect(!c.contains("TweakFlags.pick(\"t12\""))

        var bulk = req
        bulk.cleanupOfMany = [2, 7, 11]
        #expect(bulk.cleanupTargets == [2, 7, 11])
        let b = TweakContext.quickBrief(bulk, .init(repoPath: repo.path, rules: [], history: []))
        #expect(b.contains("các thay đổi #2, #7, #11"))
        #expect(b.contains("`t2`, `t7`, `t11`"))
        #expect(b.contains("còn sót"))
        #expect(!b.contains("TweakFlags.pick(\"t12\""))
        #expect(req.cleanupTargets.isEmpty)
    }

    @Test func flagUsagesSkipCommentsAndGiveLines() throws {
        let repo = Self.tempDir()
        let dir = repo.appendingPathComponent("Sources/SoulEvolutionLab/Views")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let code = """
        /// Reads `TweakFlags.pick("t12", new, old)` in a comment.
        struct A {
            var pad: Double { TweakFlags.pick("t7", 14, 10) }
            func f() { if TweakFlags.on("t2") { } else { } ; _ = TweakFlags.on("t7") }
            // if TweakFlags.on("t9") { }
        }
        """
        try code.write(to: dir.appendingPathComponent("A.swift"), atomically: true, encoding: .utf8)
        try "TweakFlags.on(\"t3\")".write(to: repo.appendingPathComponent("Sources/notes.md"), atomically: true, encoding: .utf8)
        let found = TweakFlags.usages(inRepo: repo.path)
        #expect(Set(found.keys) == ["t2", "t7"])
        #expect(found["t7"] == ["Sources/SoulEvolutionLab/Views/A.swift:3", "Sources/SoulEvolutionLab/Views/A.swift:4"])
        #expect(found["t2"] == ["Sources/SoulEvolutionLab/Views/A.swift:4"])
    }

    @Test func bugBriefAsksForAReproTestFirst() {
        let bug = BugContext(error: "Lỗi lưu ván", logTail: "error: x", trail: ["10:00 Mở màn home"], commit: "abc")
        let req = TweakRequest(id: 2, kind: .bug, lane: .quick, laneReason: "", items: [], projectId: "p", bug: bug)
        let b = TweakContext.quickBrief(req, .init(repoPath: Self.tempDir().path, rules: [], history: []))
        #expect(b.contains("Lỗi lưu ván"))
        #expect(b.contains("10:00 Mở màn home"))
        #expect(b.contains("test tái hiện"))
        #expect(b.contains("KHÔNG sửa file nào"))
        #expect(!b.contains("## Cờ bật/tắt"))
    }

    // MARK: Flags and preview guard

    @Test func flagsDefaultOnAndSwitch() {
        TweakFlags.use(fileURL: Self.tempDir().appendingPathComponent("flags.json"))
        #expect(TweakFlags.on("t1"))
        #expect(TweakFlags.pick("t1", 14, 10) == 14)
        TweakFlags.set("t1", false)
        #expect(!TweakFlags.on("t1"))
        #expect(TweakFlags.pick("t1", 14, 10) == 10)
        #expect(TweakFlags.ids(in: #"if TweakFlags.on("t7") { } .padding(TweakFlags.pick("t8", 1, 2))"#) == ["t7", "t8"])
    }

    @Test func previewRefusesWritesButAllowsReads() {
        let git = "/usr/bin/git"
        #expect(PreviewGuard.blocks(executable: "/bin/sh", arguments: ["-c", "ls"]))
        #expect(PreviewGuard.blocks(executable: "/Users/x/.local/bin/claude", arguments: ["-p"]))
        #expect(PreviewGuard.blocks(executable: git, arguments: ["-C", "/r", "merge", "--no-ff", "b"]))
        #expect(PreviewGuard.blocks(executable: git, arguments: ["-C", "/r", "-c", "user.name=x", "commit", "-m", "m"]))
        #expect(PreviewGuard.blocks(executable: git, arguments: ["-C", "/r", "worktree", "add", "/w"]))
        #expect(PreviewGuard.blocks(executable: git, arguments: ["-C", "/r", "branch", "-D", "x"]))
        #expect(PreviewGuard.blocks(executable: git, arguments: ["-C", "/r", "tag", "-a", "v1", "-m", "x"]))
        #expect(!PreviewGuard.blocks(executable: git, arguments: ["-C", "/r", "status", "--porcelain"]))
        #expect(!PreviewGuard.blocks(executable: git, arguments: ["-C", "/r", "worktree", "list", "--porcelain"]))
        #expect(!PreviewGuard.blocks(executable: git, arguments: ["-C", "/r", "branch", "--show-current"]))
        #expect(!PreviewGuard.blocks(executable: git, arguments: ["-C", "/r", "tag", "--list", "release-*"]))
        #expect(!PreviewGuard.blocks(executable: "/usr/bin/sqlite3", arguments: ["db", ".tables"]))
    }

    // MARK: Store and timing

    @Test func storeKeepsRequestsRulesAndTrail() {
        let ts = TweakStore(dir: Self.tempDir())
        var r = TweakRequest(id: 1, kind: .change, lane: .quick, laneReason: "x", items: [TweakItem(anchor: Self.anchor("a"), text: "t")], projectId: "p",
                             createdAt: Date(timeIntervalSince1970: 1_800_000_000))
        r.setStep("build", "Build", .done, "12 giây")
        r.setStep("build", "Build", .failed, "lỗi")
        #expect(r.steps.count == 1 && r.steps[0].status == .failed)
        ts.saveRequests([r])
        #expect(ts.loadRequests() == [r])
        ts.saveRules([OwnerRule(text: "giữ tiếng Việt")])
        #expect(ts.loadRules().first?.text == "giữ tiếng Việt")
        ts.saveTrail((0..<50).map { "a\($0)" })
        #expect(ts.loadTrail().count == 40)
    }

    @Test func typicalTimeIsTheMedianOfRecentRuns() {
        let runs: [TweakRequest] = [40, 200, 90].enumerated().map { i, d in
            var r = TweakRequest(id: i, kind: .change, lane: .quick, laneReason: "", items: [], projectId: "p")
            r.durationSeconds = d
            return r
        }
        #expect(TweakTiming.typicalSeconds(lane: .quick, history: runs) == 90)
        #expect(TweakTiming.typicalSeconds(lane: .config, history: runs) == nil)
        #expect(TweakTiming.text(45) == "~45 giây")
        #expect(TweakTiming.text(200) == "~3 phút")
    }

    @Test func addedTestNamesFromADiff() {
        let diff = """
        +++ b/Tests/SoulLabKitTests/X.swift
        +    @Test func savesFailedGame() {
        +    @Test("đọc lại")
        +    func readsBack() throws {
        -    @Test func removed() {}
             @Test func untouched() {}
        """
        #expect(TweakRunner.addedTests(diff: diff) == ["savesFailedGame", "readsBack"])
        #expect(TweakRunner.needsTests(["Sources/SoulEvolutionLab/Views/HomeView.swift"]) == false)
        #expect(TweakRunner.needsTests(["Sources/SoulLabKit/Portfolio.swift"]))
    }

    // MARK: Project panels

    @Test func panelsAreValidatedAndParsedFromAnAnswer() {
        let good = ProjectSlot(id: "containers", kind: .command, title: "Container", value: "docker compose ps")
        #expect(ProjectSlots.problems([good]).isEmpty)
        let bad = [
            ProjectSlot(id: "Bad Id", kind: .command, title: "", value: ""),
            ProjectSlot(id: "f", kind: .file, title: "F", value: "../secret"),
            ProjectSlot(id: "l", kind: .link, title: "L", value: "javascript:alert(1)"),
            ProjectSlot(id: "l", kind: .metric, title: "M", value: "echo 1", pattern: "(["),
        ]
        let p = ProjectSlots.problems(bad)
        #expect(p.count >= 5)
        let answer = """
        Em thêm ô đếm container.
        ```json
        [{"id": "containers", "place": "operate", "kind": "metric", "title": "Container chạy", "value": "docker ps -q | wc -l", "unit": "cái"}]
        ```
        """
        let parsed = ProjectSlots.parseAnswer(answer)
        #expect(parsed?.count == 1)
        #expect(parsed?.first?.place == .operate)
        #expect(parsed?.first?.pattern == "")
    }

    @Test func panelReadsMetricAndFile() throws {
        #expect(ProjectSlots.metric("tests: 120 passed", pattern: "") == "120")
        #expect(ProjectSlots.metric("v2 · 37 ms", pattern: #"([0-9]+) ms"#) == "37")
        let repo = Self.tempDir()
        try "dòng 1\ndòng 2".write(to: repo.appendingPathComponent("note.txt"), atomically: true, encoding: .utf8)
        let v = ProjectSlots.evaluate(ProjectSlot(id: "n", kind: .file, title: "N", value: "note.txt"), repoPath: repo.path)
        #expect(v.ok && v.text.contains("dòng 2"))
        let m = ProjectSlots.evaluate(ProjectSlot(id: "m", kind: .metric, title: "M", value: "echo 'có 42 việc'"), repoPath: repo.path)
        #expect(m.ok && m.text == "42")
        let outside = ProjectSlots.evaluate(ProjectSlot(id: "o", kind: .file, title: "O", value: "../x"), repoPath: repo.path)
        #expect(!outside.ok)
    }

    // MARK: Pictures

    static func png(_ path: String, width: Int, height: Int, paint: (Int, Int) -> (UInt8, UInt8, UInt8)) {
        var px = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height { for x in 0..<width {
            let (r, g, b) = paint(x, y)
            let o = (y * width + x) * 4
            px[o] = r; px[o + 1] = g; px[o + 2] = b
        } }
        ImageDiff.write(px, width: width, height: height, to: path)
    }

    @Test func planIsReadFromTheModelsAnswer() {
        let answer = #"""
        Đây là checklist:
        {"approach":"Thêm nút ở panel Git.","items":[{"text":"Thêm state `checkPush`","file":"Sources/SoulEvolutionLab/Views/ProjectViews.swift"},{"text":"  ","file":"x"},{"text":"Gọi git remote","file":""},{"text":"Viết test"}],"risks":["Có thể chậm khi mạng yếu"," "]}
        """#
        let p = TweakPlan.parse(answer)
        #expect(p?.items.count == 3)
        #expect(p?.items.first?.file == "Sources/SoulEvolutionLab/Views/ProjectViews.swift")
        #expect(p?.items[1].file == nil)
        #expect(p?.items.allSatisfy(\.enabled) == true)
        #expect(p?.risks == ["Có thể chậm khi mạng yếu"])
        #expect(p?.approved == false)
        #expect(TweakPlan.parse(#"{"approach":"x","items":[]}"#) == nil)
        #expect(TweakPlan.parse("không có json") == nil)
        var plan = p!
        plan.items[0].enabled = false
        #expect(plan.enabledItems.count == 2)
        #expect(plan.skippedItems.map(\.text) == ["Thêm state `checkPush`"])
    }

    @Test func planBriefAsksForAChecklistAndCodeBriefCarriesTheApprovedOne() {
        let inputs = TweakContext.Inputs(repoPath: "/nonexistent", rules: [], history: [])
        var req = TweakRequest(id: 7, kind: .change, lane: .quick, laneReason: "", items: [TweakItem(anchor: nil, text: "đổi nền")], projectId: "p")
        let planning = TweakContext.quickBrief(req, inputs, mode: .plan)
        #expect(planning.contains("chỉ lập checklist, CHƯA sửa file nào"))
        #expect(planning.contains("## Cờ bật/tắt"))   // the flag rule is still part of the context
        req.planNotes = ["thêm test"]
        #expect(TweakContext.quickBrief(req, inputs, mode: .plan).contains("thêm test"))

        // Before approval the code brief has no checklist; after it, only the ticked jobs, and a report per job.
        req.plan = TweakPlan(approach: "a", items: [PlanItem(id: "1", text: "việc một", file: "A.swift"), PlanItem(id: "2", text: "việc hai", enabled: false)])
        #expect(!TweakContext.quickBrief(req, inputs).contains("Checklist sếp đã duyệt"))
        req.plan?.approved = true
        let coding = TweakContext.quickBrief(req, inputs)
        #expect(coding.contains("Checklist sếp đã duyệt"))
        #expect(coding.contains("1. việc một (`A.swift`)"))
        #expect(coding.contains("KHÔNG làm:\n- việc hai"))
        #expect(coding.contains("từng việc của checklist đã làm hay chưa"))
    }

    @Test func planStatesAreOpenAndOneOfThemIsActive() {
        #expect(TweakState.planning.isActive)
        #expect(!TweakState.awaitingPlan.isActive)
        #expect(!TweakState.awaitingPlan.isFinished && !TweakState.planning.isFinished)
        #expect(TweakState.awaitingPlan.label == "Chờ sếp duyệt checklist")
    }

    @Test func requestsWrittenBeforeThePlanStillLoad() throws {
        // A request saved by an older build has no `plan`, `planNotes` or `versionTag`.
        let req = TweakRequest(id: 3, kind: .change, lane: .quick, laneReason: "", items: [], projectId: "p")
        let data = try JSONEncoder().encode(req)
        var obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        for k in ["plan", "planNotes", "versionTag", "askChecklist", "versionBump", "versionMode"] { obj.removeValue(forKey: k) }
        let old = try JSONSerialization.data(withJSONObject: obj)
        let back = try JSONDecoder().decode(TweakRequest.self, from: old)
        #expect(back.plan == nil && back.planNotes == nil && back.versionTag == nil && back.askChecklist == nil && back.versionBump == nil)
    }

    @Test func finishedStatesAreTheOnesWithNothingLeftToDecide() {
        let done: [TweakState] = [.applied, .rejected, .rolledBack, .ticketed]
        for s in done { #expect(s.isFinished) }
        for s in [TweakState.queued, .working, .checking, .ready, .applying, .failed] { #expect(!s.isFinished) }
    }

    @Test func diffFindsTheChangedBox() {
        let dir = Self.tempDir()
        let a = dir.appendingPathComponent("a.png").path, b = dir.appendingPathComponent("b.png").path, out = dir.appendingPathComponent("d.png").path
        Self.png(a, width: 40, height: 30) { _, _ in (240, 240, 240) }
        Self.png(b, width: 40, height: 30) { x, y in (x >= 10 && x < 20 && y >= 5 && y < 10) ? (20, 20, 200) : (240, 240, 240) }
        let r = ImageDiff.compare(before: a, after: b, output: out)
        #expect(r?.sameSize == true)
        #expect(r?.box == CGRect(x: 10, y: 5, width: 10, height: 5))
        #expect(abs((r?.changedRatio ?? 0) - 50.0 / 1200.0) < 0.0001)
        #expect(FileManager.default.fileExists(atPath: out))
        let same = ImageDiff.compare(before: a, after: a, output: nil)
        #expect(same?.box == nil && same?.changedRatio == 0)
        let c = dir.appendingPathComponent("c.png").path
        Self.png(c, width: 20, height: 30) { _, _ in (0, 0, 0) }
        // A region that changed size: the shared part is compared, the rest of “after” counts as changed.
        let grown = dir.appendingPathComponent("g.png").path
        Self.png(grown, width: 40, height: 40) { _, _ in (240, 240, 240) }
        let g = ImageDiff.compare(before: a, after: grown, output: out)
        #expect(g?.sameSize == false)
        #expect(g?.box == CGRect(x: 0, y: 30, width: 40, height: 10))
        #expect(ImageDiff.compare(before: a, after: c, output: nil)?.sameSize == false)
    }

    // MARK: Workspace on a real git repo

    static func git(_ args: [String], _ cwd: String) {
        _ = try? ProcessRunner.run(executable: GitInspector.gitBinary()!, arguments: ["-C", cwd, "-c", "user.name=t", "-c", "user.email=t@t"] + args)
    }

    @Test func workspaceBranchesCommitsMergesAndReverts() throws {
        let root = Self.tempDir()
        let repo = root.appendingPathComponent("repo").path
        try FileManager.default.createDirectory(atPath: repo, withIntermediateDirectories: true)
        Self.git(["init", "-q", "-b", "main"], repo)
        try "a\n".write(toFile: repo + "/View.swift", atomically: true, encoding: .utf8)
        Self.git(["add", "-A"], repo)
        Self.git(["commit", "-q", "-m", "init"], repo)

        let paths = LabPaths(rootDir: root.appendingPathComponent("lab"))
        try paths.ensureDirectories()
        let ws = TweakWorkspace(repo: repo, paths: paths)
        var req = TweakRequest(id: 7, kind: .change, lane: .quick, laneReason: "", items: [], projectId: "p")
        let (branch, base) = try TweakRunner.prepare(ws, request: req)
        #expect(branch == "tweak/t7")
        #expect(!base.isEmpty)
        #expect(TweakRunner.commitAll(ws, message: "nothing") == false)

        try "b\n".write(toFile: ws.path + "/View.swift", atomically: true, encoding: .utf8)
        #expect(TweakRunner.commitAll(ws, message: "Sửa My Lab #7"))
        #expect(TweakRunner.changedFiles(ws, base: base) == ["View.swift"])

        // Another round on the same request goes back to its branch.
        req.branch = branch
        req.baseCommit = base
        _ = try TweakRunner.prepare(ws, request: req)
        #expect(try String(contentsOfFile: ws.path + "/View.swift", encoding: .utf8) == "b\n")

        // An unsaved edit of the same file in the repo stops the merge.
        try "dirty\n".write(toFile: repo + "/View.swift", atomically: true, encoding: .utf8)
        #expect(TweakRunner.apply(repo: repo, branch: branch, changed: ["View.swift"], message: "m").ok == false)
        Self.git(["checkout", "--", "View.swift"], repo)

        let merged = TweakRunner.apply(repo: repo, branch: branch, changed: ["View.swift"], message: "Sửa My Lab #7")
        #expect(merged.ok)
        #expect(try String(contentsOfFile: repo + "/View.swift", encoding: .utf8) == "b\n")
        TweakRunner.dropBranch(ws, branch: branch)

        let back = TweakRunner.revert(repo: repo, mergeCommit: merged.mergeCommit, message: "back")
        #expect(back.ok)
        #expect(try String(contentsOfFile: repo + "/View.swift", encoding: .utf8) == "a\n")

        // The next request starts clean from the repo's HEAD in the same folder (the warm build stays).
        let next = TweakRequest(id: 8, kind: .change, lane: .quick, laneReason: "", items: [], projectId: "p")
        let (b2, base2) = try TweakRunner.prepare(ws, request: next)
        #expect(b2 == "tweak/t8")
        #expect(base2 == TweakRunner.headCommit(repo: repo))
        #expect(try String(contentsOfFile: ws.path + "/View.swift", encoding: .utf8) == "a\n")

        // Code only in the working tree: the request starts from that code (a snapshot), the repo's index and files stay as they were.
        try FileManager.default.createDirectory(atPath: repo + "/Sources/App", withIntermediateDirectories: true)
        try "new\n".write(toFile: repo + "/Sources/App/New.swift", atomically: true, encoding: .utf8)
        try "a\nlocal\n".write(toFile: repo + "/View.swift", atomically: true, encoding: .utf8)
        #expect(!TweakRunner.uncommittedSources(repo: repo).isEmpty)
        let snapReq = TweakRequest(id: 9, kind: .change, lane: .quick, laneReason: "", items: [], projectId: "p")
        let (b3, base3) = try TweakRunner.prepare(ws, request: snapReq)
        #expect(base3 != TweakRunner.headCommit(repo: repo))
        #expect(!TweakRunner.isInHistory(repo: repo, base: base3))
        #expect(try String(contentsOfFile: ws.path + "/Sources/App/New.swift", encoding: .utf8) == "new\n")
        #expect(try String(contentsOfFile: ws.path + "/View.swift", encoding: .utf8) == "a\nlocal\n")
        let status = try ProcessRunner.run(executable: GitInspector.gitBinary()!, arguments: ["-C", repo, "status", "--porcelain"]).stdout
        #expect(status.contains("?? Sources/"))
        #expect(status.contains(" M View.swift"))

        try "new\nchanged\n".write(toFile: ws.path + "/Sources/App/New.swift", atomically: true, encoding: .utf8)
        #expect(TweakRunner.commitAll(ws, message: "Sửa My Lab #9"))
        // “Áp dụng” puts the change on the files without a commit; “Quay lại” takes it off.
        let head = TweakRunner.headCommit(repo: repo)
        let patched = TweakRunner.applyPatch(repo: repo, base: base3, branch: b3, patchFile: root.appendingPathComponent("t9.patch"))
        #expect(patched.ok)
        #expect(patched.mergeCommit.hasPrefix(TweakRunner.patchPrefix))
        #expect(TweakRunner.headCommit(repo: repo) == head)
        #expect(try String(contentsOfFile: repo + "/Sources/App/New.swift", encoding: .utf8) == "new\nchanged\n")
        #expect(try String(contentsOfFile: repo + "/View.swift", encoding: .utf8) == "a\nlocal\n")
        #expect(TweakRunner.revert(repo: repo, mergeCommit: patched.mergeCommit, message: "back").ok)
        #expect(try String(contentsOfFile: repo + "/Sources/App/New.swift", encoding: .utf8) == "new\n")

        // The file moved on since: the patch no longer fits and nothing is touched.
        try "other\n".write(toFile: repo + "/Sources/App/New.swift", atomically: true, encoding: .utf8)
        #expect(TweakRunner.applyPatch(repo: repo, base: base3, branch: b3, patchFile: root.appendingPathComponent("t9b.patch")).ok == false)
        #expect(try String(contentsOfFile: repo + "/Sources/App/New.swift", encoding: .utf8) == "other\n")

        // “Sửa My Lab”'s workspace is not listed as a worktree of the project.
        let porcelain = "worktree \(repo)\nHEAD abc\nbranch refs/heads/main\n\nworktree \(ws.path)\nHEAD def\nbranch refs/heads/tweak/t9\n"
        #expect(GitInspector.parseWorktrees(porcelain, mainRepoPath: repo).map(\.path) == [repo])
    }
    /// #27 (09/12/2026): «cửa sổ Sửa My Lab lớn hơn» was coded, then refused as protected. Its view is guarded instead: the owner confirms.
    @Test func theTweakCentersOwnViewAsksTheOwnerInsteadOfBlocking() {
        let view = "Sources/SoulEvolutionLab/Tweak/TweakCenterView.swift"
        #expect(!TweakContext.isProtected(view))
        #expect(TweakContext.isGuarded(view))
        #expect(TweakContext.isProtected("Sources/SoulEvolutionLab/Tweak/TweakCenter.swift"))
        let a = Self.anchor("popup.tweak-center", file: "SoulEvolutionLab/Tweak/TweakCenterView.swift")
        let lane = TweakContext.suggestLane(kind: .change, items: [TweakItem(anchor: a, text: "lớn hơn")])
        #expect(lane.lane == .quick)
        #expect(lane.reason.contains("sếp xác nhận riêng"))
        var req = TweakRequest(id: 27, kind: .change, lane: .quick, laneReason: "", items: [TweakItem(anchor: a, text: "lớn hơn")], projectId: "p")
        let scope = TweakContext.scope(changed: [view], request: req)
        #expect(scope.protected.isEmpty && scope.outOfScope.isEmpty && scope.guarded == [view])
        req.guardedFiles = scope.guarded
        #expect(req.needsScopeConfirmation && !req.blockedByProtected)
    }

    // MARK: Tinh chỉnh

    /// A repo whose `CardView` reads flag t3 in its body, and `OtherView` reads nothing.
    static func refineRepo() throws -> URL {
        let repo = Self.tempDir()
        let dir = repo.appendingPathComponent("Sources/SoulEvolutionLab/Views")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let code = """
        struct CardView: View {
            var body: some View {
                Text("a").padding(TweakFlags.pick("t3", 14, 10))
            }
        }

        struct OtherView: View {
            var body: some View {
                Text("b")
            }
        }
        """
        try code.write(to: dir.appendingPathComponent("Cards.swift"), atomically: true, encoding: .utf8)
        return repo
    }

    static func applied(_ id: Int, anchor: EditAnchor?) -> TweakRequest {
        var r = TweakRequest(id: id, kind: .change, lane: .quick, laneReason: "", items: [TweakItem(anchor: anchor, text: "thẻ to hơn")], projectId: "p")
        r.state = .applied
        r.flagged = true
        r.changedFiles = ["Sources/SoulEvolutionLab/Views/Cards.swift"]
        return r
    }

    @Test func refinementSharesTheFlagButNotTheBranchName() {
        var r = TweakRequest(id: 9, kind: .change, lane: .quick, laneReason: "", items: [], projectId: "p")
        #expect(r.flagId == "t9")
        r.refines = 3
        #expect(r.flagId == "t3")
    }

    @Test func regionWithAFlaggedChangeSuggestsRefiningIt() throws {
        let repo = try Self.refineRepo()
        let file = "SoulEvolutionLab/Views/Cards.swift"
        let card = Self.anchor("home.card", file: file, line: 3)
        let other = Self.anchor("home.other", file: file, line: 9)
        let flags = TweakFlags.usages(inRepo: repo.path)
        // #3 was asked elsewhere but its flag is read inside the card; #4 was asked on the other view itself.
        let three = Self.applied(3, anchor: Self.anchor("home.header"))
        let four = Self.applied(4, anchor: other)
        var all = [three, four]
        let fourFlag = flags.merging(["t4": ["Sources/SoulEvolutionLab/Views/Cards.swift:99"]]) { a, _ in a }
        #expect(TweakRefine.candidates(for: card, repo: repo.path, all: all, flagsInCode: fourFlag, isOn: { _ in true }).map(\.id) == [3])
        #expect(TweakRefine.candidates(for: other, repo: repo.path, all: all, flagsInCode: fourFlag, isOn: { _ in true }).map(\.id) == [4])
        // Off, cleaned, or already being refined or cleaned: nothing to offer.
        #expect(TweakRefine.candidates(for: card, repo: repo.path, all: all, flagsInCode: fourFlag, isOn: { $0 != "t3" }).isEmpty)
        #expect(TweakRefine.candidates(for: card, repo: repo.path, all: all, flagsInCode: [:], isOn: { _ in true }).isEmpty)
        var refining = TweakRequest(id: 5, kind: .change, lane: .quick, laneReason: "", items: [], projectId: "p")
        refining.refines = 3
        refining.state = .ready
        all.append(refining)
        #expect(TweakRefine.blocker(three, in: all, flagsInCode: fourFlag, isOn: { _ in true }) == "Đang có tinh chỉnh #5 của #3.")
        #expect(TweakRefine.candidates(for: card, repo: repo.path, all: all, flagsInCode: fourFlag, isOn: { _ in true }).isEmpty)
        // Once that refinement is applied, #3 (not #5) is offered again: a refinement is never a root.
        all[2].state = .applied
        #expect(TweakRefine.candidates(for: card, repo: repo.path, all: all, flagsInCode: fourFlag, isOn: { _ in true }).map(\.id) == [3])
        #expect(TweakRefine.blocker(all[2], in: all, flagsInCode: fourFlag, isOn: { _ in true }) == nil)
        var cleanup = TweakRequest(id: 6, kind: .change, lane: .quick, laneReason: "", items: [], projectId: "p")
        cleanup.cleanupOfMany = [3, 4]
        all.append(cleanup)
        #expect(TweakRefine.blocker(three, in: all, flagsInCode: fourFlag, isOn: { _ in true }) == "Đang dọn cờ của #3 (#6).")
    }

    @Test func refineBriefGoesOnBehindTheSameFlag() throws {
        let repo = try Self.refineRepo()
        var parent = Self.applied(3, anchor: Self.anchor("home.card", file: "SoulEvolutionLab/Views/Cards.swift", line: 3))
        parent.summary = "Đổi padding thẻ sau cờ t3."
        var req = TweakRequest(id: 7, kind: .change, lane: .quick, laneReason: "", items: [TweakItem(anchor: parent.items[0].anchor, text: "nhỏ lại chút")], projectId: "p")
        req.refines = 3
        let b = TweakContext.quickBrief(req, .init(repoPath: repo.path, rules: [], history: [parent, req]))
        #expect(b.contains("## Tinh chỉnh thay đổi #3"))
        #expect(b.contains("#3 sếp yêu cầu: thẻ to hơn"))
        #expect(b.contains("Sources/SoulEvolutionLab/Views/Cards.swift:3"))
        #expect(b.contains("KHÔNG tạo cờ mới"))
        #expect(!b.contains("## Cờ bật/tắt"))
        #expect(!b.contains("\"t7\""))
    }

    @Test func newChangeIsToldWhereOtherFlagsLive() throws {
        let repo = try Self.refineRepo()
        let req = TweakRequest(id: 8, kind: .change, lane: .quick, laneReason: "",
                               items: [TweakItem(anchor: Self.anchor("home.other", file: "SoulEvolutionLab/Views/Cards.swift", line: 9), text: "chữ đậm")], projectId: "p")
        let b = TweakContext.quickBrief(req, .init(repoPath: repo.path, rules: [], history: []))
        #expect(b.contains("## Cờ bật/tắt"))
        #expect(b.contains("- `t3` (thay đổi #3): Sources/SoulEvolutionLab/Views/Cards.swift:3"))
        #expect(b.contains("Không đặt cờ `t8` lồng bên trong"))
        // No other flag in its files: no note.
        let lone = TweakRequest(id: 8, kind: .change, lane: .quick, laneReason: "",
                                items: [TweakItem(anchor: Self.anchor("home.x"), text: "x")], projectId: "p")
        #expect(!TweakContext.quickBrief(lone, .init(repoPath: repo.path, rules: [], history: [])).contains("còn cờ trong các file này"))
    }

    // MARK: «Làm lại trên mã mới» and the quick review

    @Test func carryPutsTheOldChangeOnNewCode() throws {
        let root = Self.tempDir()
        let repo = root.appendingPathComponent("repo").path
        try FileManager.default.createDirectory(atPath: repo, withIntermediateDirectories: true)
        Self.git(["init", "-q", "-b", "main"], repo)
        try "1\n2\n3\n4\n5\n6\n7\n".write(toFile: repo + "/A.swift", atomically: true, encoding: .utf8)
        Self.git(["add", "-A"], repo)
        Self.git(["commit", "-q", "-m", "init"], repo)
        let paths = LabPaths(rootDir: root.appendingPathComponent("lab"))
        try paths.ensureDirectories()
        let ws = TweakWorkspace(repo: repo, paths: paths)

        // #9 changes line 1; the repo then changes line 7 (other lines): it goes on by itself.
        var req = TweakRequest(id: 9, kind: .change, lane: .quick, laneReason: "", items: [], projectId: "p")
        let (branch, base) = try TweakRunner.prepare(ws, request: req)
        try "one\n2\n3\n4\n5\n6\n7\n".write(toFile: ws.path + "/A.swift", atomically: true, encoding: .utf8)
        #expect(TweakRunner.commitAll(ws, message: "#9"))
        #expect(TweakRunner.hasCommits(ws, base: base, branch: branch))
        try "1\n2\n3\n4\n5\n6\nseven\n".write(toFile: repo + "/A.swift", atomically: true, encoding: .utf8)
        Self.git(["commit", "-qam", "main moves"], repo)
        #expect(TweakRunner.keepBranch(ws, branch: branch, as: branch + "-cu"))
        TweakRunner.dropBranch(ws, branch: branch)
        req.branch = ""
        req.baseCommit = ""
        _ = try TweakRunner.prepare(ws, request: req)
        #expect(TweakRunner.carry(ws, from: base, branch: branch + "-cu") == .clean)
        #expect(try String(contentsOfFile: ws.path + "/A.swift", encoding: .utf8) == "one\n2\n3\n4\n5\n6\nseven\n")
        #expect(TweakRunner.commitAll(ws, message: "#9 carried"))
        TweakRunner.dropBranch(ws, branch: branch + "-cu")

        // The review reads a checkout of its own: the branch's code and its diff, gone afterwards.
        let carriedBase = TweakRunner.headCommit(repo: repo)
        let dir = try #require(TweakRunner.reviewCheckout(ws, branch: branch, id: 9))
        #expect(try String(contentsOfFile: dir + "/A.swift", encoding: .utf8) == "one\n2\n3\n4\n5\n6\nseven\n")
        #expect(TweakRunner.diff(at: dir, base: carriedBase).contains("+one"))
        TweakRunner.removeCheckout(ws, dir)
        #expect(!FileManager.default.fileExists(atPath: dir))

        // #10 changes line 4; the repo changes the same line: a clash, marked for the model; discarding puts the workspace back.
        var req10 = TweakRequest(id: 10, kind: .change, lane: .quick, laneReason: "", items: [], projectId: "p")
        let (b10, base10) = try TweakRunner.prepare(ws, request: req10)
        try "1\n2\n3\nfour\n5\n6\nseven\n".write(toFile: ws.path + "/A.swift", atomically: true, encoding: .utf8)
        #expect(TweakRunner.commitAll(ws, message: "#10"))
        try "1\n2\n3\nFOUR\n5\n6\nseven\n".write(toFile: repo + "/A.swift", atomically: true, encoding: .utf8)
        Self.git(["commit", "-qam", "main same line"], repo)
        #expect(TweakRunner.keepBranch(ws, branch: b10, as: b10 + "-cu"))
        TweakRunner.dropBranch(ws, branch: b10)
        req10.branch = ""
        req10.baseCommit = ""
        _ = try TweakRunner.prepare(ws, request: req10)
        #expect(TweakRunner.carry(ws, from: base10, branch: b10 + "-cu") == .conflicts(["A.swift"]))
        #expect(TweakRunner.conflictMarkers(ws, files: ["A.swift"]) == ["A.swift"])
        TweakRunner.discard(ws)
        #expect(TweakRunner.conflictMarkers(ws, files: ["A.swift"]).isEmpty)
        #expect(try String(contentsOfFile: ws.path + "/A.swift", encoding: .utf8) == "1\n2\n3\nFOUR\n5\n6\nseven\n")

        // Nothing to put on (the old branch is gone): failed, and the caller codes from scratch.
        if case .failed = TweakRunner.carry(ws, from: base10, branch: "tweak/khong-co") {} else { Issue.record("expected .failed") }
        #expect(!TweakRunner.hasCommits(ws, base: base10, branch: "tweak/khong-co"))
    }

    @Test func reviewBriefCarriesTheOwnersWordsRulesAndLastRound() {
        var req = TweakRequest(id: 12, kind: .change, lane: .quick, laneReason: "",
                               items: [TweakItem(anchor: Self.anchor("home.header"), text: "Nút lưu nhỏ lại")], projectId: "p")
        req.feedback = ["giữ màu cũ"]
        var finding = ReviewFinding(reviewId: 0, index: 1, severity: .medium, location: "A.swift:3", text: "Nút vẫn to")
        finding.gist = "Nút vẫn to ở màn hẹp"
        req.review = TweakReview(provider: "codex", model: "gpt", verdict: "revise", findings: [finding], round: 0)
        let brief = TweakContext.reviewBrief(req, diff: "+ TweakFlags.on(\"t12\")", summary: "Đã thu nhỏ", pictures: [(before: "/x/b.png", after: "/x/a.png")])
        #expect(brief.contains("Nút lưu nhỏ lại"))
        #expect(brief.contains("giữ màu cũ"))
        #expect(brief.contains("`t12`"))
        #expect(brief.contains("Nút vẫn to ở màn hẹp"))
        #expect(brief.contains("trước `/x/b.png`, sau `/x/a.png`"))
        #expect(brief.contains("KỊCH BẢN"))
        #expect(brief.hasSuffix("PHÁN QUYẾT: reject"))

        var refine = req
        refine.refines = 5
        #expect(TweakContext.reviewBrief(refine, diff: "", summary: "", pictures: []).contains("tinh chỉnh của #5"))
    }

    @Test func quickReviewDefaultsToHeavyAndMediumInScopePoints() {
        var a = ReviewFinding(reviewId: 0, index: 1, severity: .major, location: "", text: "a")
        var b = ReviewFinding(reviewId: 0, index: 2, severity: .medium, location: "", text: "b")
        b.outOfScope = true
        var c = ReviewFinding(reviewId: 0, index: 3, severity: .medium, location: "", text: "c")
        c.skippable = true
        let d = ReviewFinding(reviewId: 0, index: 4, severity: .minor, location: "", text: "d")
        a.gist = "a"
        let review = TweakReview(findings: [a, b, c, d])
        #expect(review.pointsToFix.map(\.index) == [1])
    }

    @Test func briefAfterAFreshRetryDoesNotClaimTheOldCodeIsThere() {
        var req = TweakRequest(id: 13, kind: .change, lane: .quick, laneReason: "", items: [TweakItem(anchor: nil, text: "x")], projectId: "p")
        req.feedback = ["nhỏ hơn"]
        let inputs = TweakContext.Inputs(repoPath: "/nonexistent", rules: [], history: [])
        #expect(TweakContext.quickBrief(req, inputs).contains("sửa tiếp từ đó"))
        req.freshStart = true
        let fresh = TweakContext.quickBrief(req, inputs)
        #expect(!fresh.contains("sửa tiếp từ đó"))
        #expect(fresh.contains("CHƯA có bản trước"))
        #expect(TweakContext.carryBrief(req, files: ["A.swift"]).contains("`A.swift`"))
    }
}

@Suite("Sửa My Lab: crash report")
struct CrashReportTests {
    @Test func ipsReportIsCutToExceptionAndCrashedThread() {
        let header = #"{"app_name":"SoulEvolutionLab","bug_type":"309"}"#
        let body = #"""
        {"exception":{"type":"EXC_BREAKPOINT","signal":"SIGTRAP"},"termination":{"indicator":"Trace/BPT trap: 5"},
         "faultingThread":1,"usedImages":[{"name":"SoulEvolutionLab"},{"name":"SwiftUI"}],
         "threads":[{"frames":[{"imageIndex":1,"symbol":"idle"}]},
                    {"frames":[{"imageIndex":0,"symbol":"TweakCenter.pick(_:)","sourceFile":"TweakCenter.swift","sourceLine":42},
                               {"imageIndex":1,"symbol":"ViewGraph.update"}]}]}
        """#
        let r = CrashReports.summarize(header + "\n" + body)
        #expect(r.headline == "EXC_BREAKPOINT SIGTRAP")
        #expect(r.excerpt.contains("Luồng bị lỗi 1"))
        #expect(r.excerpt.contains("SoulEvolutionLab TweakCenter.pick(_:) (TweakCenter.swift:42)"))
        #expect(!r.excerpt.contains("idle"))
        #expect(CrashReports.summarize("not json").headline == "báo cáo lỗi")
    }

}
