import SwiftUI

/// Renders a whole Markdown document the way a reader expects: headings, tables as aligned columns, bullet and numbered lists,
/// quotes, code blocks and rules. Inline `**bold**`, `` `code` `` and links go through `MarkdownText`.
/// Used for plan cards, review results and item descriptions written by the models.
struct MarkdownDocument: View {
    @Environment(\.colorScheme) private var scheme
    let source: String
    var baseSize: CGFloat = 13

    init(_ source: String, baseSize: CGFloat = 13) {
        self.source = source
        self.baseSize = baseSize
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(MarkdownBlock.parse(source).enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func view(for block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            MarkdownText(text)
                .font(.system(size: level <= 1 ? baseSize + 6 : (level == 2 ? baseSize + 3 : baseSize + 1), weight: .bold))
                .foregroundColor(LiquidPalette.textPrimary(scheme))
                .padding(.top, level <= 2 ? 6 : 2)
        case .paragraph(let text):
            MarkdownText(text)
                .font(.system(size: baseSize))
                .foregroundColor(LiquidPalette.textPrimary(scheme))
                .fixedSize(horizontal: false, vertical: true)
        case .list(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(item.marker)
                            .font(.system(size: baseSize, weight: .semibold, design: item.marker == "•" ? .default : .rounded))
                            .foregroundColor(LiquidPalette.accentBlue)
                            .frame(minWidth: 14, alignment: .trailing)
                        MarkdownText(item.text)
                            .font(.system(size: baseSize))
                            .foregroundColor(LiquidPalette.textPrimary(scheme))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, CGFloat(item.indent) * 16)
                }
            }
        case .quote(let text):
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5).fill(LiquidPalette.accentBlue.opacity(0.6)).frame(width: 3)
                MarkdownText(text)
                    .font(.system(size: baseSize))
                    .foregroundColor(LiquidPalette.textSecondary(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .code(let text):
            Text(text)
                .font(.system(size: baseSize - 1.5, design: .monospaced))
                .foregroundColor(LiquidPalette.textPrimary(scheme))
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(LiquidPalette.textPrimary(scheme).opacity(0.05)))
        case .rule:
            Divider().padding(.vertical, 2)
        case .table(let header, let rows):
            tableView(header: header, rows: rows)
        }
    }

    private func tableView(header: [String], rows: [[String]]) -> some View {
        let columns = max(header.count, rows.map(\.count).max() ?? 0)
        let weights = MarkdownBlock.columnWeights(header: header, rows: rows, columns: columns)
        let line = LiquidPalette.textPrimary(scheme).opacity(0.12)
        return VStack(alignment: .leading, spacing: 0) {
            tableRow(header, columns: columns, weights: weights, bold: true)
                .background(LiquidPalette.accentBlue.opacity(0.10))
            ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                Rectangle().fill(line).frame(height: 1)
                tableRow(row, columns: columns, weights: weights, bold: false)
                    .background(i % 2 == 1 ? LiquidPalette.textPrimary(scheme).opacity(0.03) : Color.clear)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(line, lineWidth: 1))
    }

    private func tableRow(_ cells: [String], columns: Int, weights: [CGFloat], bold: Bool) -> some View {
        WeightedRow(weights: weights, spacing: 0) {
            ForEach(0..<columns, id: \.self) { c in
                MarkdownText(c < cells.count ? cells[c] : "")
                    .font(.system(size: baseSize - 0.5, weight: bold ? .semibold : .regular))
                    .foregroundColor(LiquidPalette.textPrimary(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Lays its children side by side with widths proportional to `weights`; the row is as tall as its tallest child.
/// Every row of a table uses the same weights, so the columns line up.
struct WeightedRow: Layout {
    let weights: [CGFloat]
    var spacing: CGFloat = 0

    private func widths(total: CGFloat, count: Int) -> [CGFloat] {
        let w = (0..<count).map { $0 < weights.count ? max(weights[$0], 0.01) : 1 }
        let sum = w.reduce(0, +)
        let free = max(0, total - spacing * CGFloat(max(count - 1, 0)))
        return w.map { free * $0 / sum }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let total = proposal.width ?? 600
        let ws = widths(total: total, count: subviews.count)
        let height = zip(subviews, ws).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0
        return CGSize(width: total, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let ws = widths(total: bounds.width, count: subviews.count)
        var x = bounds.minX
        for (view, w) in zip(subviews, ws) {
            view.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading, proposal: ProposedViewSize(width: w, height: bounds.height))
            x += w + spacing
        }
    }
}

enum MarkdownBlock: Equatable {
    struct ListItem: Equatable {
        let marker: String
        let text: String
        let indent: Int
    }

    case heading(Int, String)
    case paragraph(String)
    case list([ListItem])
    case quote(String)
    case code(String)
    case rule
    case table(header: [String], rows: [[String]])

    static func parse(_ source: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var list: [ListItem] = []
        var quote: [String] = []
        var table: [[String]] = []
        var code: [String]?

        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: " "))); paragraph = [] }
            if !list.isEmpty { blocks.append(.list(list)); list = [] }
            if !quote.isEmpty { blocks.append(.quote(quote.joined(separator: " "))); quote = [] }
            if !table.isEmpty {
                let header = table[0]
                blocks.append(.table(header: header, rows: Array(table.dropFirst())))
                table = []
            }
        }

        for raw in source.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if var c = code {
                if line.hasPrefix("```") { blocks.append(.code(c.joined(separator: "\n"))); code = nil } else { c.append(raw); code = c }
                continue
            }
            if line.hasPrefix("```") { flush(); code = []; continue }
            if line.isEmpty { flush(); continue }

            if line.hasPrefix("|") {
                if table.isEmpty { flush() }
                let cells = splitRow(line)
                if cells.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } && !$0.isEmpty }) { continue }  // |---|:--:|
                table.append(cells)
                continue
            } else if !table.isEmpty {
                flush()
            }

            if let h = heading(line) { flush(); blocks.append(.heading(h.0, h.1)); continue }
            if line == "---" || line == "***" || line == "___" { flush(); blocks.append(.rule); continue }
            if line.hasPrefix(">") {
                if !paragraph.isEmpty || !list.isEmpty { flush() }
                quote.append(String(line.dropFirst()).trimmingCharacters(in: .whitespaces))
                continue
            }
            if let item = listItem(raw) {
                if !paragraph.isEmpty || !quote.isEmpty { flush() }
                list.append(item)
                continue
            }
            if !list.isEmpty, raw.hasPrefix("  ") {
                // A continuation line of the previous list item.
                let last = list.removeLast()
                list.append(ListItem(marker: last.marker, text: last.text + " " + line, indent: last.indent))
                continue
            }
            if !list.isEmpty || !quote.isEmpty { flush() }
            paragraph.append(line)
        }
        if let c = code { blocks.append(.code(c.joined(separator: "\n"))) }
        flush()
        return blocks
    }

    static func heading(_ line: String) -> (Int, String)? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        return (hashes, line.dropFirst(hashes + 1).trimmingCharacters(in: .whitespaces))
    }

    static func listItem(_ raw: String) -> ListItem? {
        let indent = raw.prefix { $0 == " " }.count / 2
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
            return ListItem(marker: "•", text: String(line.dropFirst(2)), indent: indent)
        }
        let digits = line.prefix { $0.isNumber }
        if !digits.isEmpty, digits.count <= 3 {
            let rest = line.dropFirst(digits.count)
            if rest.hasPrefix(". ") || rest.hasPrefix(") ") {
                return ListItem(marker: "\(digits).", text: String(rest.dropFirst(2)), indent: indent)
            }
        }
        return nil
    }

    static func splitRow(_ line: String) -> [String] {
        var t = line
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") { t.removeLast() }
        // Keep `|` inside inline code (`a|b`) as part of the cell.
        var cells: [String] = []
        var current = ""
        var inCode = false
        for ch in t {
            if ch == "`" { inCode.toggle() }
            if ch == "|" && !inCode { cells.append(current.trimmingCharacters(in: .whitespaces)); current = "" } else { current.append(ch) }
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    /// Wider columns for longer text, within limits so a short column stays readable and a long one does not crowd the rest.
    static func columnWeights(header: [String], rows: [[String]], columns: Int) -> [CGFloat] {
        (0..<columns).map { c in
            let lengths = ([header] + rows).map { c < $0.count ? $0[c].count : 0 }
            let typical = Double(lengths.max() ?? 0) * 0.6 + Double(lengths.reduce(0, +)) / Double(max(lengths.count, 1)) * 0.4
            return CGFloat(min(max(typical, 8), 70))
        }
    }
}
