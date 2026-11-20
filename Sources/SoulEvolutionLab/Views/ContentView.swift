import SoulLabKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var store: LabStore
    @State private var showRegisterProject = false
    @State private var projectFilter = ""

    private var filteredProjects: [Project] {
        let q = projectFilter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return store.projects }
        return store.projects.filter { $0.name.lowercased().contains(q) || $0.id.lowercased().contains(q) }
    }

    var body: some View {
        ZStack {
            LiquidCanvasBackground()

            HStack(spacing: 16) {
                // Floating Liquid Glass Sidebar (matches docs/UI.png)
                sidebarPanel
                    .frame(width: 248)

                // Floating Liquid Glass Main Content Panel
                VStack(spacing: 0) {
                    statusBanners
                    detailView
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .liquidGlassPanel(cornerRadius: 22, opacity: 0.50)
            }
            .padding(.top, 30)
            .padding([.horizontal, .bottom], 18)
        }
        .sheet(isPresented: $showRegisterProject) {
            RegisterProjectSheet()
                .environmentObject(store)
                .preferredColorScheme(.dark)
        }
    }

    private var sidebarPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            // App Brand Header
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.45, green: 0.68, blue: 1.0), Color(red: 0.34, green: 0.32, blue: 0.88)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 34, height: 34)
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Soul Lab")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(LiquidPalette.textPrimary)
                    Text("SoulCore · Claude · agy")
                        .font(.system(size: 10.5))
                        .foregroundColor(LiquidPalette.textMuted)
                }
                Spacer()
            }
            .padding(.top, 4)

            // Primary Navigation
            VStack(spacing: 4) {
                navRow(.overview, title: "Tổng quan", icon: "sparkles")
                navRow(.inbox, title: "Hộp duyệt chung", icon: "tray.full", badge: store.inboxItems.count)
                navRow(.items, title: "Mục cải tiến", icon: "list.bullet.rectangle", badge: store.selectedProjectItems.count, badgeMuted: true)

                if store.selectedProject?.hasEvolutionPlugin == true {
                    navRow(.evidence, title: "Bằng chứng", icon: "doc.text.magnifyingglass")
                    navRow(.budget, title: "Ngân sách & Hiệu năng", icon: "chart.bar.xaxis")
                    navRow(.decisions, title: "Quyết định", icon: "checkmark.shield")
                }
            }

            Divider().overlay(Color.white.opacity(0.08))

            // Projects Section
            HStack {
                Text("DỰ ÁN")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(1.0)
                    .foregroundColor(LiquidPalette.textMuted)
                Spacer()
                Button {
                    showRegisterProject = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(LiquidPalette.accentBlue)
                        .padding(4)
                        .background(Circle().fill(Color.white.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .help("Đăng ký dự án mới")
            }

            LiquidSearchField(placeholder: "Tìm dự án...", text: $projectFilter)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 8) {
                    ForEach(filteredProjects) { project in
                        let selected = project.id == store.selectedProjectId
                        let openCount = store.allItems.filter { $0.projectId == project.id && !$0.state.isTerminal }.count
                        Button {
                            store.selectProject(project.id)
                        } label: {
                            HStack(alignment: .top, spacing: 8) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(project.id.uppercased())
                                        .font(.system(size: 12, weight: .bold, design: .rounded))
                                        .foregroundColor(LiquidPalette.accentBlue)
                                    Text(project.name)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundColor(LiquidPalette.textPrimary)
                                    Text("\(openCount) đang mở · ưu tiên \(project.priority)")
                                        .font(.system(size: 11))
                                        .foregroundColor(LiquidPalette.textMuted)
                                }
                                Spacer()
                                lightDot(store.projectLight(for: project))
                                    .padding(.top, 4)
                            }
                            .padding(11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .liquidGlassCard(cornerRadius: 13, highlighted: selected)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Spacer(minLength: 4)

            // Bottom Global Controls: Budget Pill + Refresh + Emergency STOP
            VStack(spacing: 8) {
                if let budget = store.dbBundle?.budget {
                    let pct = Int((budget.tokenFraction * 100).rounded())
                    HStack {
                        Text("Ngân sách ngày")
                            .font(.system(size: 10.5))
                            .foregroundColor(LiquidPalette.textMuted)
                        Spacer()
                        Text("\(formatTokens(budget.totalTokens)) (\(pct)%)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(pct > 80 ? LiquidPalette.accentCoral : LiquidPalette.accentEmerald)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .liquidGlassCard(cornerRadius: 10)
                }

                HStack(spacing: 8) {
                    Button {
                        store.refreshAll()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.clockwise")
                            Text("Làm mới")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LiquidGlassButtonStyle())

                    Button {
                        store.toggleStop()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: store.isStopped ? "play.fill" : "stop.fill")
                            Text(store.isStopped ? "Gỡ STOP" : "STOP")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: store.isStopped ? LiquidPalette.accentAmber : LiquidPalette.accentCoral))
                    .help("Kích hoạt ~/.soul-lab/STOP và dừng mọi tiến trình con (Q14)")
                }
            }
        }
        .padding(16)
        .liquidGlassPanel(cornerRadius: 22, opacity: 0.56)
    }

    private func navRow(_ dest: SidebarDestination, title: String, icon: String, badge: Int = 0, badgeMuted: Bool = false) -> some View {
        let active = store.destination == dest
        return Button {
            store.destination = dest
        } label: {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundColor(active ? LiquidPalette.accentBlue : LiquidPalette.textSecondary)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 13.5, weight: active ? .semibold : .regular))
                    .foregroundColor(active ? LiquidPalette.textPrimary : LiquidPalette.textSecondary)
                Spacer()
                if badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(badgeMuted ? Color.white.opacity(0.10) : LiquidPalette.accentCoral.opacity(0.85)))
                        .foregroundColor(.white)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(active ? Color.white.opacity(0.10) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(active ? Color.white.opacity(0.16) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var statusBanners: some View {
        if store.isBusy {
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.65)
                Text(store.busyMessage).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary)
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background(LiquidPalette.accentBlue.opacity(0.18))
        }
        if let err = store.bannerError {
            HStack {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(LiquidPalette.accentCoral)
                Text(err).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary).textSelection(.enabled)
                Spacer()
                Button("Đóng") { store.bannerError = nil }.buttonStyle(LiquidGlassButtonStyle())
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background(LiquidPalette.accentCoral.opacity(0.18))
        }
        if let ok = store.bannerSuccess {
            HStack {
                Image(systemName: "checkmark.circle.fill").foregroundColor(LiquidPalette.accentEmerald)
                Text(ok).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary).textSelection(.enabled)
                Spacer()
                Button("Đóng") { store.bannerSuccess = nil }.buttonStyle(LiquidGlassButtonStyle())
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background(LiquidPalette.accentEmerald.opacity(0.16))
        }
    }

    @ViewBuilder
    private var detailView: some View {
        switch store.destination {
        case .inbox:
            InboxView()
        case .overview:
            OverviewView()
        case .items:
            ItemsView()
        case .evidence:
            EvidenceView()
        case .budget:
            BudgetPerformanceView()
        case .decisions:
            DecisionsView()
        }
    }

    private func lightDot(_ light: ProjectLight) -> some View {
        let color: Color = {
            switch light {
            case .waitingOwner: return LiquidPalette.accentCoral
            case .failed: return LiquidPalette.accentCoral
            case .running: return LiquidPalette.accentBlue
            case .idle: return LiquidPalette.accentEmerald
            }
        }()
        return Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .shadow(color: color.opacity(0.75), radius: 4)
    }
}

func formatTokens(_ count: Int) -> String {
    if count >= 1_000_000 {
        return String(format: "%.1fM", Double(count) / 1_000_000.0)
    } else if count >= 1_000 {
        return String(format: "%.1fk", Double(count) / 1_000.0)
    }
    return "\(count)"
}
