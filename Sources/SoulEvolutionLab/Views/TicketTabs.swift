import SoulLabKit
import SwiftUI

// `TicketTab` (and where «Xem» leads) lives in SoulLabKit/TicketNavigation.swift so it can be unit-tested.

/// One file of a unified diff.
struct PatchFile: Identifiable {
    let path: String
    let lines: [String]
    var id: String { path }
    var added: Int { lines.filter { $0.hasPrefix("+") && !$0.hasPrefix("+++") }.count }
    var removed: Int { lines.filter { $0.hasPrefix("-") && !$0.hasPrefix("---") }.count }

    /// Splits `git diff` output at each «diff --git a/… b/…».
    static func split(_ patch: String) -> [PatchFile] {
        var out: [PatchFile] = []
        var path: String?
        var lines: [String] = []
        for line in patch.components(separatedBy: .newlines) {
            if line.hasPrefix("diff --git ") {
                if let p = path { out.append(PatchFile(path: p, lines: lines)) }
                path = line.components(separatedBy: " b/").last ?? line
                lines = [line]
            } else if path != nil {
                lines.append(line)
            }
        }
        if let p = path { out.append(PatchFile(path: p, lines: lines)) }
        return out
    }
}

/// The tab bar under the decision box; a badge says where something waits.
struct TicketTabBar: View {
    @Environment(\.colorScheme) private var scheme
    @Binding var selection: TicketTab
    let badges: [TicketTab: (text: String, alert: Bool)]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(TicketTab.allCases) { tab in
                let on = selection == tab
                Button {
                    withAnimation(.easeInOut(duration: 0.12)) { selection = tab }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.icon).font(.system(size: 11, weight: .semibold))
                        Text(tab.title).font(.system(size: 12.5, weight: on ? .bold : .medium))
                        if let b = badges[tab] {
                            Text(b.text).font(.system(size: 10.5, weight: .bold))
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .foregroundColor(.white)
                                .background(Capsule().fill(b.alert ? LiquidPalette.accentCoral : LiquidPalette.accentBlue.opacity(0.8)))
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .foregroundColor(on ? LiquidPalette.textPrimary(scheme) : LiquidPalette.textSecondary(scheme))
                    .background(RoundedRectangle(cornerRadius: 9).fill(on ? LiquidPalette.accentBlue.opacity(0.16) : Color.clear))
                }
                .buttonStyle(.plain)
                .pointerCursor()
            }
            Spacer()
        }
        .padding(4)
        .liquidGlassCard(cornerRadius: 12)
    }
}
