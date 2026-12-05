import SoulLabKit
import SwiftUI

/// «PHIÊN BẢN v1.8 → [Giữ nguyên | Patch · v1.8.1 | Minor · v1.9 | Major · v2.0]»: the AI's advice and the owner's choice,
/// with one sentence on what the choice does to the commit. Used by «AI chuẩn bị commit» and «Sửa My Lab».
struct VersionBumpRow: View {
    @Environment(\.colorScheme) private var scheme
    let version: ProjectVersion
    @Binding var bump: ProjectVersion.Bump
    var aiBump: ProjectVersion.Bump?
    var reason: String = ""
    /// «AI đề xuất» when the model advised; «Gợi ý» when it is the lab's own default.
    var adviceLabel: String = "AI đề xuất"
    /// How the version is written (tag, commit subject, file); nil hides the choice.
    var mode: Binding<ProjectVersion.WriteMode>? = nil
    /// What the current choice does (from `ProjectVersion.effect`); empty for «Giữ nguyên».
    var effect: String = ""

    private func label(_ b: ProjectVersion.Bump) -> String {
        b == .none ? b.label : "\(b.label) · \(version.nextText(b) ?? "")"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("PHIÊN BẢN").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                Text(version.text).font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundColor(LiquidPalette.textPrimary(scheme))
                Image(systemName: "arrow.right").font(.system(size: 10, weight: .bold)).foregroundColor(LiquidPalette.textMuted(scheme))
                Picker("", selection: $bump) {
                    ForEach(ProjectVersion.Bump.allCases, id: \.self) { b in Text(label(b)).tag(b) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 520)
                Spacer(minLength: 0)
            }
            if let mode, bump != .none {
                HStack(spacing: 10) {
                    Text("GHI BẰNG").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                    Picker("", selection: mode) {
                        ForEach(version.modes, id: \.self) { m in Text(m.label).tag(m) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 380)
                    Spacer(minLength: 0)
                }
            }
            if let ai = aiBump {
                (Text("\(adviceLabel) ").foregroundColor(LiquidPalette.textMuted(scheme))
                    + Text(ai == .none ? "giữ nguyên" : "\(ai.label.lowercased()) (\(ai.meaning))").fontWeight(.semibold).foregroundColor(LiquidPalette.textSecondary(scheme))
                    + Text(reason.isEmpty ? "" : ": \(reason)").foregroundColor(LiquidPalette.textMuted(scheme)))
                    .font(.system(size: 11.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if bump != .none, !effect.isEmpty {
                Label(effect, systemImage: "arrow.up.forward.circle")
                    .font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentBlue)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 10)
    }
}
