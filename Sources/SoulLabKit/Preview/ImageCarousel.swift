import Foundation

/// Popup xem ảnh có slider (mục #43): bấm một ảnh trong dải ảnh lab chụp, bộ Trước / Sau của «Sửa My Lab» hay ảnh phần tử
/// của ý giao diện thì mở popup đúng ảnh đó, chuyển ảnh bằng ‹ › / ← → / dải ảnh nhỏ thay vì mở Preview ở ngoài app.
/// Phần này chỉ giữ danh sách và chỉ số hiện tại (không phụ thuộc UI) để test được.
public struct ImageCarousel: Equatable, Sendable, Identifiable {
    public struct Item: Equatable, Sendable, Identifiable {
        public var id: String
        /// PNG on disk; nil when the screen could not be captured.
        public var path: String?
        public var title: String
        public var subtitle: String
        public var problems: [String]

        public init(id: String, path: String?, title: String, subtitle: String = "", problems: [String] = []) {
            self.id = id
            self.path = path
            self.title = title
            self.subtitle = subtitle
            self.problems = problems
        }

        /// The path when the file is still there (artifacts can be cleaned up while the card is open).
        public var existingPath: String? {
            guard let path, FileManager.default.fileExists(atPath: path) else { return nil }
            return path
        }
    }

    /// A new value each time a popup opens, so `.sheet(item:)` presents it even for the same list.
    public let id: UUID
    public let items: [Item]
    public private(set) var index: Int

    public init(items: [Item], startingAt start: Int = 0) {
        self.id = UUID()
        self.items = items
        self.index = items.isEmpty ? 0 : min(max(start, 0), items.count - 1)
    }

    /// Opens at the item with `id`, or at the first one when it is not in the list.
    public init(items: [Item], startingAtId startId: String) {
        self.init(items: items, startingAt: items.firstIndex { $0.id == startId } ?? 0)
    }

    public var current: Item? { items.indices.contains(index) ? items[index] : nil }
    public var canGoPrevious: Bool { index > 0 }
    public var canGoNext: Bool { index + 1 < items.count }

    /// «3/12»; empty for an empty list.
    public var position: String { items.isEmpty ? "" : "\(index + 1)/\(items.count)" }

    /// Stops at the ends (no wrap-around), so ← on the first picture does nothing.
    public mutating func next() { if canGoNext { index += 1 } }
    public mutating func previous() { if canGoPrevious { index -= 1 } }

    /// Out-of-range indexes are ignored.
    public mutating func select(_ i: Int) { if items.indices.contains(i) { index = i } }
}

extension LabShot.Shot {
    /// «điện thoại» / «máy tính», or the viewport id the project declared.
    public var viewportLabel: String {
        switch viewport {
        case "mobile": return "điện thoại"
        case "desktop": return "máy tính"
        default: return viewport
        }
    }

    public var carouselItem: ImageCarousel.Item {
        ImageCarousel.Item(id: key, path: file, title: name, subtitle: "\(viewportLabel) · \(route)", problems: problems)
    }
}

extension LabShot.Manifest {
    /// The order of the strip and of the popup: phone frames first, then by screen id.
    public var orderedShots: [LabShot.Shot] {
        shots.sorted { ($0.viewport == "mobile" ? 0 : 1, $0.id) < ($1.viewport == "mobile" ? 0 : 1, $1.id) }
    }
}
