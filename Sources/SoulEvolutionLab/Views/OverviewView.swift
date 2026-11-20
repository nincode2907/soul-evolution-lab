import SoulLabKit
import SwiftUI

struct OverviewView: View {
    @EnvironmentObject var store: LabStore

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                headerBar

                // Status Strip (matching UI.png pill bar)
                statusStrip

                // 4 KPI / Level 3 Gate Cards Row
                if let evo = store.evolution, !evo.level3Gates.isEmpty {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        ForEach(evo.level3Gates) { gate in
                            LiquidKPICard(
                                label: gate.name,
                                value: "\(gate.score)/\(gate.maxScore)",
                                subtitle: gate.threshold,
                                valueColor: gate.score >= 20 ? LiquidPalette.accentEmerald : (gate.score >= 12 ? LiquidPalette.accentAmber : LiquidPalette.accentCoral)
                            )
                        }
                    }
                }

                // Next Steps Table as Glass Rows
                if let evo = store.evolution, !evo.nextSteps.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("VIỆC KẾ TIẾP (STATE.MD)")
                                .font(.system(size: 11, weight: .semibold))
                                .tracking(0.8)
                                .foregroundColor(LiquidPalette.textMuted)
                            Spacer()
                            Text("Cập nhật: \(evo.updatedAt)")
                                .font(.system(size: 11.5))
                                .foregroundColor(LiquidPalette.textMuted)
                        }

                        ForEach(evo.nextSteps) { step in
                            HStack(alignment: .top, spacing: 14) {
                                Text("STEP-\(step.index)")
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundColor(LiquidPalette.accentBlue)
                                    .frame(width: 64, alignment: .leading)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(step.task)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundColor(LiquidPalette.textPrimary)
                                    Text(step.status)
                                        .font(.system(size: 12))
                                        .foregroundColor(LiquidPalette.textSecondary)
                                        .lineLimit(2)
                                    Text("Bước kế: \(step.nextAction)")
                                        .font(.system(size: 11.5))
                                        .foregroundColor(LiquidPalette.textMuted)
                                        .lineLimit(2)
                                }
                                Spacer()
                            }
                            .padding(14)
                            .liquidGlassCard(cornerRadius: 14)
                        }
                    }
                }

                // Git & Worktrees Card
                if let git = store.gitStatus {
                    gitCard(git)
                }

                // CLI Probes + Where we are
                if let evo = store.evolution {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("HIỆN TRẠNG & CLI")
                            .font(.system(size: 11, weight: .semibold))
                            .tracking(0.8)
                            .foregroundColor(LiquidPalette.textMuted)
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(evo.whereWeAre, id: \.self) { line in
                                HStack(alignment: .top, spacing: 8) {
                                    Circle().fill(LiquidPalette.accentBlue).frame(width: 5, height: 5).padding(.top, 6)
                                    Text(line).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary).textSelection(.enabled)
                                }
                            }
                            Divider().overlay(Color.white.opacity(0.08))
                            HStack(spacing: 14) {
                                LiquidPill(
                                    text: "claude: \(store.claudeProbe?.installed == true ? (store.claudeProbe?.version ?? "OK") : "thiếu")",
                                    dotColor: store.claudeProbe?.installed == true ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral
                                )
                                LiquidPill(
                                    text: "agy: \(store.agyProbe?.installed == true ? (store.agyProbe?.version ?? "OK") : "thiếu")",
                                    dotColor: store.agyProbe?.installed == true ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral
                                )
                                Spacer()
                                Text("~/.soul-lab")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(LiquidPalette.textMuted)
                            }
                        }
                        .padding(14)
                        .liquidGlassCard(cornerRadius: 15)
                    }
                }
            }
            .padding(24)
        }
    }

    private var headerBar: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    LiquidPill(text: "Dự án", tint: LiquidPalette.textSecondary)
                    if let evo = store.evolution {
                        LiquidPill(text: "Cấp \(evo.level) / 7 · \(evo.progress)%", dotColor: LiquidPalette.accentEmerald, tint: LiquidPalette.accentEmerald, filled: true)
                    }
                }
                Text(store.selectedProject?.name ?? "SoulCore")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundColor(LiquidPalette.textPrimary)
            }
            Spacer()
            if let p = store.selectedProject {
                HStack(spacing: 8) {
                    Text(p.id.uppercased())
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundColor(LiquidPalette.textMuted)
                        .padding(.trailing, 6)
                    Button {
                        GitInspector.openInVSCode(path: p.repoPath)
                    } label: {
                        Label("VS Code", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    .buttonStyle(LiquidGlassButtonStyle())
                    Button {
                        GitInspector.openInTerminal(path: p.repoPath)
                    } label: {
                        Label("Terminal", systemImage: "terminal")
                    }
                    .buttonStyle(LiquidGlassButtonStyle())
                }
            }
        }
    }

    private var statusStrip: some View {
        let items = store.selectedProjectItems
        let waiting = items.filter { $0.state.needsOwnerAttention }.count
        let active = items.filter { $0.state.isActive }.count
        let merged = items.filter { $0.state == .merged }.count
        let open = items.filter { !$0.state.isTerminal }.count

        return HStack(spacing: 12) {
            LiquidPill(text: "Đang mở  \(open)", tint: LiquidPalette.accentBlue, filled: true)
            LiquidPill(text: "Chờ sếp duyệt  \(waiting)", dotColor: LiquidPalette.accentCoral)
            LiquidPill(text: "Đang chạy  \(active)", dotColor: LiquidPalette.accentBlue)
            LiquidPill(text: "Đã gộp  \(merged)", dotColor: LiquidPalette.accentEmerald)
            if let git = store.gitStatus {
                LiquidPill(text: "↑ \(git.aheadCount) chưa push", dotColor: LiquidPalette.accentAmber)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .liquidGlassCard(cornerRadius: 14)
    }

    private func gitCard(_ git: GitStatusSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("GIT & WORKTREES")
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.8)
                .foregroundColor(LiquidPalette.textMuted)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    LiquidPill(text: "nhánh \(git.branch)", dotColor: LiquidPalette.accentBlue)
                    LiquidPill(text: "HEAD \(git.headCommit)")
                    if !git.dirtyFiles.isEmpty {
                        LiquidPill(text: "\(git.dirtyFiles.count) file chưa commit", dotColor: LiquidPalette.accentAmber, tint: LiquidPalette.accentAmber)
                    }
                    Spacer()
                }

                if !git.worktrees.isEmpty {
                    Divider().overlay(Color.white.opacity(0.08))
                    ForEach(git.worktrees) { wt in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(wt.branch) (\(wt.head))")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundColor(LiquidPalette.textPrimary)
                                Text(wt.path)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(LiquidPalette.textMuted)
                            }
                            Spacer()
                            Button("VS Code") { GitInspector.openInVSCode(path: wt.path) }
                                .buttonStyle(LiquidGlassButtonStyle())
                            Button("Terminal") { GitInspector.openInTerminal(path: wt.path) }
                                .buttonStyle(LiquidGlassButtonStyle())
                        }
                    }
                }
            }
            .padding(14)
            .liquidGlassCard(cornerRadius: 15)
        }
    }
}
