import Foundation
import Testing
@testable import SoulLabKit

@Suite("SoulCore's rules stay with SoulCore: other projects get the generic brief, review and forbidden paths")
struct ProjectRulesTests {
    static let soulOnly = ["N1", "Q29", "KeywordRegexRatchetTest", "soul-evaluator", "PromptComposer.php", "ký ức", "config/soul.php", "storage/app/private"]

    static func brief(evolution: Bool, kind: ItemKind = .fix) throws -> String {
        let box = Sandbox()
        let db = try LabDatabase(path: ":memory:")
        let project = Project(id: evolution ? "soulcore" : "noteos", name: evolution ? "SoulCore" : "noteOS", repoPath: box.root.path,
                              plugins: evolution ? ["evolution"] : [])
        try db.upsertProject(project)
        let item = try db.createItem(projectId: project.id, title: "Sửa X", summary: "Mô tả", kind: kind)
        return try BriefBuilder.buildAndWritePacket(paths: box.paths, project: project, item: item, role: .implement, evidence: []).content
    }

    @Test("A project without the evolution plugin gets none of SoulCore's rules, in any item kind")
    func genericBrief() throws {
        for kind in ItemKind.allCases {
            let text = try Self.brief(evolution: false, kind: kind)
            for word in Self.soulOnly { #expect(!text.contains(word), "«\(word)» in a noteOS brief (\(kind))") }
            #expect(text.contains("# My Lab — Brief cho vai: IMPLEMENT"))
            #expect(text.contains("Không đọc hay sửa `.env`") && text.contains("không `git push`") && text.contains("dịch vụ dùng chung"))
        }
    }

    @Test("SoulCore keeps its own rules and the eval exception")
    func soulBrief() throws {
        let text = try Self.brief(evolution: true)
        for word in ["N1", "Q29", "KeywordRegexRatchetTest", "PromptComposer.php"] { #expect(text.contains(word)) }
        #expect(try Self.brief(evolution: true, kind: .eval).contains("Ngoại lệ cho mục loại «Đánh giá»"))
    }

    @Test("Forbidden paths: SoulCore's list for SoulCore; elsewhere only secret env files, in any folder")
    func forbidden() {
        let files = ["docs/guide.html", "eval/cases.json", "storage/app/private/x", ".env", "apps/api/.env", ".env.local", ".env.example", "web/.env.example", "app/A.ts"]
        #expect(BriefBuilder.violatesForbiddenPaths(files, evolution: false) == [".env", "apps/api/.env", ".env.local"])
        let soul = BriefBuilder.violatesForbiddenPaths(files, evolution: true)
        #expect(soul.contains("docs/guide.html") && soul.contains("eval/cases.json") && soul.contains("storage/app/private/x"))
    }

    @Test("Review: SoulCore checks N1–N6, regex and measurements; other projects check rules, test hacks and verify commands")
    func review() {
        let card = ResultCard(id: 1, projectId: "p", itemId: 1, diffStat: "1 file", patchPath: "/x", verifySummary: "test: ĐẠT", verdict: "offer", reasons: "", createdAt: "")
        let generic = ImprovementEngine.reviewInstruction(card: card, patch: "", comparisons: [], soul: false)
        #expect(!generic.contains("N1") && !generic.contains("N6") && !generic.contains("regex") && !generic.contains("Số đo trước/sau") && !generic.contains("PHPUnit"))
        #expect(generic.contains("quy tắc riêng của dự án") && generic.contains("test bị tắt"))
        let soul = ImprovementEngine.reviewInstruction(card: card, patch: "", comparisons: [], soul: true)
        #expect(soul.contains("N1–N6") && soul.contains("regex") && soul.contains("Số đo trước/sau"))
    }
}

@Suite("Real brief (only with SOUL_LAB_BRIEF=<project id>)")
struct RealBriefCheck {
    @Test("Prints the brief a real project would get now", .enabled(if: ProcessInfo.processInfo.environment["SOUL_LAB_BRIEF"] != nil))
    func printBrief() throws {
        let id = ProcessInfo.processInfo.environment["SOUL_LAB_BRIEF"]!
        let db = try LabDatabase(path: LabPaths().databaseURL.path)
        let project = try #require(try db.listProjects().first { $0.id == id })
        let item = try #require(try db.listItems(projectId: id).last)
        let box = Sandbox()
        let text = try BriefBuilder.buildAndWritePacket(paths: box.paths, project: project, item: item, role: .implement, evidence: []).content
        print("BRIEF-BEGIN\n" + text.prefix(2600) + "\nBRIEF-END")
    }
}
