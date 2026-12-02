import SoulLabKit
import SwiftUI

/// History of an item's states as a vertical timeline, newest on top: coloured dot, Vietnamese state name, who did it,
/// local time («01/12 · 16:07»), and the reason of a failure on its own line in red.
struct StateTimelineView: View {
    @Environment(\.colorScheme) private var scheme
    let events: [ItemEvent]
    /// A gate re-test ticket: «result_ready» reads «Đã đo».
    var gateTest = false

    var body: some View {
        let ordered = events.sorted { $0.at == $1.at ? $0.id > $1.id : $0.at > $1.at }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("LỊCH SỬ TRẠNG THÁI")
                    .font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                Spacer()
                Text("\(events.count) bước · mới nhất trên cùng")
                    .font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(ordered.enumerated()), id: \.element.id) { index, ev in
                    row(ev, isFirst: index == 0, isLast: index == ordered.count - 1)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14)
    }

    private func row(_ ev: ItemEvent, isFirst: Bool, isLast: Bool) -> some View {
        let to = ItemState(rawValue: ev.toState)
        let from = ItemState(rawValue: ev.fromState)
        let color = Self.color(for: to)
        let failed = to == .failed
        return HStack(alignment: .top, spacing: 12) {
            // Rail with the dot
            VStack(spacing: 0) {
                Rectangle().fill(isFirst ? Color.clear : LiquidPalette.textMuted(scheme).opacity(0.25)).frame(width: 2, height: 6)
                Circle()
                    .fill(color)
                    .frame(width: isFirst ? 12 : 9, height: isFirst ? 12 : 9)
                    .overlay(Circle().stroke(color.opacity(0.35), lineWidth: isFirst ? 4 : 0))
                Rectangle().fill(isLast ? Color.clear : LiquidPalette.textMuted(scheme).opacity(0.25)).frame(width: 2).frame(maxHeight: .infinity)
            }
            .frame(width: 14)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(gateTest && to == .resultReady ? "Đã đo" : (to?.label ?? ev.toState))
                        .font(.system(size: 13, weight: isFirst ? .bold : .semibold))
                        .foregroundColor(failed ? LiquidPalette.accentCoral : LiquidPalette.textPrimary(scheme))
                    if let from, ev.fromState != "none" {
                        Text("từ \(from.label)")
                            .font(.system(size: 11))
                            .foregroundColor(LiquidPalette.textMuted(scheme))
                    }
                    Text(Self.actorLabel(ev.actor))
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill((ev.actor == "owner" ? LiquidPalette.accentAmber : LiquidPalette.accentBlue).opacity(0.15)))
                        .foregroundColor(ev.actor == "owner" ? LiquidPalette.accentAmber : LiquidPalette.accentBlue)
                    Spacer()
                    Text(Self.timeText(ev.at))
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundColor(LiquidPalette.textMuted(scheme))
                }
                if !ev.note.isEmpty {
                    Text(ev.note)
                        .font(.system(size: 12))
                        .foregroundColor(failed ? LiquidPalette.accentCoral.opacity(0.9) : LiquidPalette.textSecondary(scheme))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.bottom, isLast ? 0 : 12)
        }
    }

    static func color(for state: ItemState?) -> Color {
        switch state {
        case .failed, .discarded, .cancelled: return LiquidPalette.accentCoral
        case .planReady, .resultReady, .pausedLimit: return LiquidPalette.accentAmber
        case .merged, .planApproved: return LiquidPalette.accentEmerald
        case .planning, .working, .measuring: return LiquidPalette.accentBlue
        default: return Color.gray
        }
    }

    static func actorLabel(_ actor: String) -> String {
        switch actor {
        case "owner": return "Sếp"
        case "engine": return "Lab"
        case "lead": return "Lead"
        default: return actor
        }
    }

    private static let outFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd/MM · HH:mm"
        return f
    }()

    /// `2026-12-01T09:07:56Z` → `01/12 · 16:07` in the Mac's time zone.
    static func timeText(_ iso: String) -> String {
        let f = ISO8601DateFormatter()
        if let d = f.date(from: iso) { return outFormatter.string(from: d) }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: iso) { return outFormatter.string(from: d) }
        return String(iso.prefix(16)).replacingOccurrences(of: "T", with: " ")
    }
}
