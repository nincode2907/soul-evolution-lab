import Foundation
import Testing
@testable import SoulLabKit

/// #43: pictures open in a slider popup inside the app instead of Preview.
@Suite("Image slider popup: start, next / previous, empty list, strip order")
struct ImageCarouselTests {
    private static func items(_ n: Int) -> [ImageCarousel.Item] {
        (0..<n).map { ImageCarousel.Item(id: "s\($0)", path: "/x/s\($0).png", title: "Màn \($0)") }
    }

    private static func shot(_ id: String, _ viewport: String, file: String? = "/x/a.png", problems: [String] = []) -> LabShot.Shot {
        LabShot.Shot(id: id, name: id.uppercased(), route: "/#/\(id)", viewport: viewport, file: file, ok: file != nil, problems: problems)
    }

    @Test("Opens at the picture that was clicked and shows «3/12»")
    func start() {
        let c = ImageCarousel(items: Self.items(12), startingAt: 2)
        #expect(c.index == 2)
        #expect(c.current?.id == "s2")
        #expect(c.position == "3/12")
        #expect(ImageCarousel(items: Self.items(12), startingAtId: "s7").index == 7)
    }

    @Test("Next and previous stop at the ends instead of wrapping")
    func ends() {
        var c = ImageCarousel(items: Self.items(3), startingAt: 0)
        #expect(!c.canGoPrevious && c.canGoNext)
        c.previous()
        #expect(c.index == 0)
        c.next(); c.next()
        #expect(c.index == 2 && !c.canGoNext && c.canGoPrevious)
        c.next()
        #expect(c.index == 2)
        c.previous()
        #expect(c.index == 1)
    }

    @Test("An empty list has no current picture and does not move")
    func empty() {
        var c = ImageCarousel(items: [], startingAt: 4)
        #expect(c.current == nil)
        #expect(c.position == "")
        #expect(!c.canGoNext && !c.canGoPrevious)
        c.next(); c.previous(); c.select(0)
        #expect(c.index == 0 && c.current == nil)
    }

    @Test("Out-of-range starts are clamped, out-of-range picks and unknown ids are ignored")
    func outOfRange() {
        #expect(ImageCarousel(items: Self.items(5), startingAt: 99).index == 4)
        #expect(ImageCarousel(items: Self.items(5), startingAt: -3).index == 0)
        #expect(ImageCarousel(items: Self.items(5), startingAtId: "nope").index == 0)
        var c = ImageCarousel(items: Self.items(5), startingAt: 1)
        c.select(9); c.select(-1)
        #expect(c.index == 1)
        c.select(3)
        #expect(c.index == 3)
    }

    @Test("The popup keeps the strip's order: phone frames first, then by screen id")
    func stripOrder() {
        let manifest = LabShot.Manifest(base: "", takenAt: "", shots: [
            Self.shot("b", "desktop"), Self.shot("a", "desktop"), Self.shot("b", "mobile"), Self.shot("a", "mobile"),
        ])
        let shots = manifest.orderedShots
        #expect(shots.map(\.key) == ["a-mobile", "b-mobile", "a-desktop", "b-desktop"])
        let c = ImageCarousel(items: shots.map(\.carouselItem), startingAtId: "a-desktop")
        #expect(c.position == "3/4")
        #expect(c.current?.subtitle == "máy tính · /#/a")
    }

    @Test("A screen that was not captured or whose file is gone has no picture, but stays in the list")
    func missingFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("carousel-\(UUID().uuidString).png")
        try Data([0x89]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let failed = Self.shot("x", "mobile", file: nil, problems: ["không chụp được: timeout"]).carouselItem
        #expect(failed.existingPath == nil)
        #expect(failed.problems == ["không chụp được: timeout"])
        #expect(failed.subtitle.hasPrefix("điện thoại"))
        #expect(ImageCarousel.Item(id: "gone", path: "/no/such/file.png", title: "").existingPath == nil)
        #expect(ImageCarousel.Item(id: "here", path: file.path, title: "").existingPath == file.path)
        let c = ImageCarousel(items: [failed, ImageCarousel.Item(id: "here", path: file.path, title: "")], startingAt: 0)
        #expect(c.items.count == 2 && c.current?.id == "x-mobile")
    }
}
