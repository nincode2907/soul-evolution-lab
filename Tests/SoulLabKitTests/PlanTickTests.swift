import Foundation
import Testing
@testable import SoulLabKit

/// Owner 09/12/2026: Lingora's Mốc 1 was merged and «Lộ trình» still showed 0/5; the coder of #30 wrote SHA-256 by hand
/// because the brief barred a new package.
@Suite("Merge ticks the plan; the code brief asks for a minimal fix")
struct PlanTickTests {
    static let plan = """
    # Kế hoạch: Language learn

    ## Mốc 1 · Khung app, kho kiến thức có liên kết và ôn từ vựng

    Xong khi: chạy được.

    - [ ] Dựng máy chủ Rust
    - [x] Nạp từ điển
      - [ ] việc con
    - [ ] Sếp ôn thử từ N5 _(sếp dùng thử)_

    ### Ghi chú trong mốc
    - [ ] cũng thuộc mốc 1

    ## Mốc 2 · Thẻ kanji

    - [ ] Thẻ ôn kanji
    """

    @Test func onlyTheMilestonesOwnTasksAreTickedAndTheOwnersStayOpen() {
        let r = ProjectRoadmap.tickMilestone(Self.plan, milestone: "Mốc 1 ·  Khung app, kho kiến thức có liên kết và ôn từ vựng")
        #expect(r.ticked == 3)
        #expect(r.text.contains("- [x] Dựng máy chủ Rust"))
        #expect(r.text.contains("  - [x] việc con"))
        #expect(r.text.contains("- [x] cũng thuộc mốc 1"))
        #expect(r.text.contains("- [ ] Sếp ôn thử từ N5 _(sếp dùng thử)_"))
        #expect(r.text.contains("- [ ] Thẻ ôn kanji"))
        let roadmap = ProjectRoadmap.parse(r.text, file: "docs/plan.md")
        #expect(roadmap.sections.first?.doneCount == 3)

        #expect(ProjectRoadmap.tickMilestone(Self.plan, milestone: "Mốc 9 · Không có").ticked == 0)
        #expect(ProjectRoadmap.tickMilestone(r.text, milestone: "Mốc 1 · Khung app, kho kiến thức có liên kết và ôn từ vựng").ticked == 0)
    }

    @Test func afterAMergeThePlanIsTickedAndCommittedOnMainAlone() throws {
        let box = Sandbox()
        let repo = box.makeRepo(files: ["docs/plan.md": Self.plan, "notes.txt": "a"])
        let db = try LabDatabase(path: ":memory:")
        let project = Project(id: "p", name: "P", repoPath: repo)
        try db.upsertProject(project)
        let item = try db.createItem(projectId: "p", title: "Mốc 1 · Khung app, kho kiến thức có liên kết và ôn từ vựng", summary: "", kind: .capability)
        let engine = ImprovementEngine(paths: box.paths, db: db)
        // The owner's unrelated edit stays out of the lab's commit.
        try "b".write(toFile: repo + "/notes.txt", atomically: true, encoding: .utf8)

        let tick = try #require(engine.tickPlanAfterMerge(project: project, item: item))
        #expect(tick.file == "docs/plan.md" && tick.ticked == 3)
        #expect(box.git(repo, ["log", "-1", "--format=%s"]) == "Tick \(item.title) trong docs/plan.md (#\(item.id) đã gộp)")
        #expect(box.git(repo, ["show", "--name-only", "--format=", "HEAD"]) == "docs/plan.md")
        #expect(box.git(repo, ["status", "--porcelain"]) == "M notes.txt")
        #expect(ProjectRoadmap.load(repoPath: repo)?.doneCount == 4)

        // Nothing left to tick: no commit.
        #expect(engine.tickPlanAfterMerge(project: project, item: item) == nil)
        // The owner is editing the plan: left alone.
        let other = try db.createItem(projectId: "p", title: "Mốc 2 · Thẻ kanji", summary: "", kind: .capability)
        try (Self.plan + "\n").write(toFile: repo + "/docs/plan.md", atomically: true, encoding: .utf8)
        #expect(engine.tickPlanAfterMerge(project: project, item: other) == nil)
        #expect(box.git(repo, ["log", "-1", "--format=%s"]).hasPrefix("Tick Mốc 1"))
    }

    @Test func theCodeBriefAllowsARefusalAndForbidsRewritingAPackage() {
        #expect(ImprovementEngine.reworkRules.contains("Sửa vừa đủ"))
        #expect(ImprovementEngine.reworkRules.contains("«không sửa — <lý do>"))
        #expect(BriefBuilder.genericInvariantBlocks.contains("đừng tự viết lại thứ một gói phổ biến đã làm"))
        #expect(BriefBuilder.fixedInvariantBlocks.contains("cần gói X"))
    }
}
