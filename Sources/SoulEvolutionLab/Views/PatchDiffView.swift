import SwiftUI

/// A `git diff` as the owner reads it: files on the left (+/− counts), the chosen file's lines on the right,
/// added lines green, removed red, hunk headers blue. Used by the ticket «Diff» tab and by «Sửa My Lab».
struct PatchDiffView: View {
    @Environment(\.colorScheme) private var scheme
    let files: [PatchFile]
    @Binding var selection: String?
    var minHeight: CGFloat = 420
    var listWidth: CGFloat = 230
    /// A short word per file (path → «sửa tiếp» / «mới đụng»), shown under its name.
    var tags: [String: String] = [:]
    /// Fixes blank panes: fresh scroll view per file, eager stack, and a note for files without diff lines.
    var robust = false

    private var picked: PatchFile? { files.first { $0.path == selection } ?? files.first }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(files) { f in
                    Button { selection = f.path } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text((f.path as NSString).lastPathComponent).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                            HStack(spacing: 6) {
                                if let tag = tags[f.path] {
                                    Text(tag).font(.system(size: 9.5, weight: .bold))
                                        .foregroundColor(tag == "mới đụng" ? LiquidPalette.accentBlue : LiquidPalette.accentAmber)
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(Capsule().fill((tag == "mới đụng" ? LiquidPalette.accentBlue : LiquidPalette.accentAmber).opacity(0.14)))
                                }
                                Text((f.path as NSString).deletingLastPathComponent).font(.system(size: 10)).foregroundColor(LiquidPalette.textMuted(scheme)).lineLimit(1)
                                Spacer()
                                Text("+\(f.added)").font(.system(size: 10.5, weight: .bold, design: .monospaced)).foregroundColor(LiquidPalette.accentEmerald)
                                Text("−\(f.removed)").font(.system(size: 10.5, weight: .bold, design: .monospaced)).foregroundColor(LiquidPalette.accentCoral)
                            }
                        }
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                        .background(RoundedRectangle(cornerRadius: 8).fill(picked?.path == f.path ? LiquidPalette.accentBlue.opacity(0.16) : Color.clear))
                    }
                    .buttonStyle(.plain)
                    .pointerCursor()
                }
            }
            .frame(width: listWidth)
            .padding(6)
            .liquidGlassCard(cornerRadius: 12)

            if let picked {
                if robust {
                    robustPane(picked)
                } else {
                    ScrollView([.vertical, .horizontal]) {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            ForEach(Array(picked.lines.prefix(2000).enumerated()), id: \.offset) { _, line in
                                Text(line.isEmpty ? " " : line)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(Self.lineColor(line, scheme))
                                    .fixedSize(horizontal: true, vertical: false)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 6)
                                    .background(Self.lineBackground(line))
                                    .textSelection(.enabled)
                            }
                        }
                        .frame(minHeight: minHeight, alignment: .top)
                    }
                    .frame(minHeight: minHeight)
                    .padding(6)
                    .liquidGlassCard(cornerRadius: 12)
                }
            }
        }
    }

    /// The right-hand pane when `robust`: one ScrollView per file, no lazy stack, capped at 2000 lines.
    private func robustPane(_ picked: PatchFile) -> some View {
        let hasDiffLines = picked.lines.contains { $0.hasPrefix("@@") }
        return ScrollView([.vertical, .horizontal]) {
            VStack(alignment: .leading, spacing: 1) {
                if hasDiffLines {
                    ForEach(Array(picked.lines.prefix(2000).enumerated()), id: \.offset) { _, line in
                        Text(line.isEmpty ? " " : line)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(Self.lineColor(line, scheme))
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 6)
                            .background(Self.lineBackground(line))
                            .textSelection(.enabled)
                    }
                    if picked.lines.count > 2000 {
                        Text("Chỉ hiện 2000 dòng đầu")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(LiquidPalette.accentAmber)
                            .padding(6)
                    }
                } else {
                    Text("File này không có dòng diff để hiện (nhị phân / chỉ đổi tên / đổi quyền)")
                        .font(.system(size: 12.5))
                        .foregroundColor(LiquidPalette.textMuted(scheme))
                        .padding(10)
                }
            }
            .frame(minHeight: minHeight, alignment: .top)
        }
        .id(picked.path)
        .frame(minHeight: minHeight)
        .padding(6)
        .liquidGlassCard(cornerRadius: 12)
    }

    static func lineColor(_ line: String, _ scheme: ColorScheme) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") { return LiquidPalette.accentEmerald }
        if line.hasPrefix("-") && !line.hasPrefix("---") { return LiquidPalette.accentCoral }
        if line.hasPrefix("@@") { return LiquidPalette.accentBlue }
        return LiquidPalette.textSecondary(scheme)
    }

    static func lineBackground(_ line: String) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") { return LiquidPalette.accentEmerald.opacity(0.10) }
        if line.hasPrefix("-") && !line.hasPrefix("---") { return LiquidPalette.accentCoral.opacity(0.10) }
        if line.hasPrefix("@@") { return LiquidPalette.accentBlue.opacity(0.10) }
        return Color.clear
    }
}
