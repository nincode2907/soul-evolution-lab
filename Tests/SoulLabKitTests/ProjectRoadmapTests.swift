import Foundation
import Testing
@testable import SoulLabKit

@Suite("Project roadmap and history")
struct ProjectRoadmapTests {
    @Test("Headings make sections, checkboxes count progress, plain bullets are kept but not counted, code blocks skipped")
    func parseRoadmap() {
        let text = """
        # Chess Learn AI roadmap

        Intro text is ignored.

        ## Giai đoạn 1
        - [x] Bot 9 level
        - [X] Chấm nước bằng Stockfish
          - [ ] Nested chưa xong
        - Ghi chú thường

        ## Giai đoạn 2
        1. [ ] Luyện thế cờ
        ```
        - [x] not an item
        ```

        ## Empty section
        """
        let r = ProjectRoadmap.parse(text, file: "ROADMAP.md")
        #expect(r.title == "Chess Learn AI roadmap")
        #expect(r.sections.map(\.title) == ["Giai đoạn 1", "Giai đoạn 2"])
        #expect(r.sections[0].items.map(\.done) == [true, true, false, nil])
        #expect(r.sections[0].items[2].depth == 1)
        #expect(r.sections[1].items.map(\.text) == ["Luyện thế cờ"])
        #expect(r.doneCount == 2 && r.checkCount == 4)
        #expect(abs(r.progress - 0.5) < 0.0001)
    }

    @Test("Roadmap file is found in the repo; none -> nil")
    func loadRoadmap() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("roadmap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("docs"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(ProjectRoadmap.load(repoPath: root.path) == nil)
        try "## A\n- [ ] one".write(to: root.appendingPathComponent("docs/PLAN.md"), atomically: true, encoding: .utf8)
        let r = try #require(ProjectRoadmap.load(repoPath: root.path))
        #expect(r.file == "docs/PLAN.md")
        #expect(r.checkCount == 1)
    }

    @Test("git log --shortstat output parses into entries")
    func parseHistory() {
        let text = "\u{1e}abc1234\u{1f}Add bot\u{1f}Nin\u{1f}2026-12-01T10:00:00+07:00\n\n 3 files changed, 40 insertions(+), 2 deletions(-)\n"
            + "\u{1e}def5678\u{1f}Docs only\u{1f}Nin\u{1f}2026-11-30T09:00:00+07:00\n\n 1 file changed, 5 insertions(+)\n"
        let h = GitInspector.parseHistory(text)
        #expect(h.map(\.hash) == ["abc1234", "def5678"])
        #expect(h[0].filesChanged == 3 && h[0].insertions == 40 && h[0].deletions == 2)
        #expect(h[1].filesChanged == 1 && h[1].insertions == 5 && h[1].deletions == 0)
    }
}
