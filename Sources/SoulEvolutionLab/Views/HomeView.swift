import AppKit
import SoulLabKit
import SwiftUI

/// «Nhà»: every project of the owner's workspace on one screen, where each is in its life, and what deserves attention today.
struct HomeView: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    // For screenshots: SOUL_LAB_START=newproject opens the sheet at launch.
    // SOUL_LAB_START=idea with SOUL_LAB_IDEA=<draft id> opens that saved draft of «Phòng ý tưởng».
    @State private var showNewProject = ["newproject", "idea"].contains(ProcessInfo.processInfo.environment["SOUL_LAB_START"] ?? "")
    @State private var showAllSuggestions = false
    @State private var filter = ""
    @State private var spinning = false

    private var eco: EcosystemStore { store.eco }

    private var visible: [PortfolioEntry] {
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? eco.entries : eco.entries.filter { $0.name.lowercased().contains(q) || $0.folderName.lowercased().contains(q) || $0.kind.label.lowercased().contains(q) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header.editable("home.header", "Đầu trang Nhà")
                IdeaDraftsSection(room: eco.ideas) { id in openRoom(id) }
                if !eco.suggestions.isEmpty { todayCard.editable("home.today", "Việc nên làm hôm nay") }
                if eco.entries.isEmpty {
                    if eco.scanning {
                        Text("Đang quét các project…").font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme))
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 290, maximum: 420), spacing: 12, alignment: .top)], spacing: 12) {
                            ForEach(0..<6, id: \.self) { _ in SkeletonCard() }
                        }
                    } else {
                        Text("Chưa thấy project nào trong \(Portfolio.defaultRoot).")
                            .font(.system(size: 13)).foregroundColor(LiquidPalette.textMuted(scheme)).padding(20)
                    }
                }
                section("ĐANG PHÁT TRIỂN", visible.filter { $0.stage == .building || $0.stage == .newborn })
                section("NGỦ ĐÔNG (IM HƠN \(LifecycleStage.dormantAfterDays) NGÀY)", visible.filter { $0.stage == .dormant })
                section("LƯU TRỮ", visible.filter { $0.stage == .archived })
            }
            .padding(20)
        }
        .overlay(alignment: .top) {
            // A rescan with the list already on screen: a thin bar instead of a spinner that moves the layout.
            if eco.scanning && !eco.entries.isEmpty {
                ProgressView().progressViewStyle(.linear).controlSize(.small).tint(LiquidPalette.accentBlue)
                    .padding(.horizontal, 20).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: eco.scanning)
        .onChange(of: eco.scanning) { scanning in
            // The refresh arrow turns while a scan runs and settles when it ends.
            if scanning { withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { spinning = true } }
            else { withAnimation(.easeOut(duration: 0.25)) { spinning = false } }
        }
        .onAppear {
            if eco.lastScan == nil { store.refreshEcosystem() }
            if let id = ProcessInfo.processInfo.environment["SOUL_LAB_IDEA"], eco.ideas.draft == nil { eco.ideas.open(id) }
        }
        .sheet(isPresented: $showNewProject, onDismiss: { eco.ideas.close() }) { IdeaRoomSheet(room: eco.ideas).environmentObject(store) }
    }

    private var header: some View {
        let running = eco.entries.filter { eco.runtime[$0.path]?.isRunning == true }.count
        let tracked = eco.entries.filter { $0.labProjectId != nil }.count
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Nhà").font(.system(size: 26, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                Text("\(eco.entries.count) project · \(running) đang chạy · \(tracked) lab đang theo dõi"
                     + (eco.lastScan == nil ? "" : (eco.registry == nil ? " · không đọc được Dev Hub" : " · cổng theo Dev Hub")))
                    .font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
            }
            Spacer()
            LiquidSearchField(placeholder: "Tìm project...", text: $filter).frame(width: 200)
            Button {
                store.refreshEcosystem()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.clockwise")
                        .rotationEffect(.degrees(spinning ? 360 : 0))
                    Text("Quét lại")
                }
            }
            .buttonStyle(LiquidGlassButtonStyle())
            .disabled(eco.scanning)
            Button {
                openRoom(nil)
            } label: { Label("Tạo project mới", systemImage: "plus") }
            .buttonStyle(LiquidGlassButtonStyle(prominent: true))
        }
    }

    private var todayCard: some View {
        let list = showAllSuggestions ? eco.suggestions : Array(eco.suggestions.prefix(6))
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("HÔM NAY NÊN LÀM GÌ").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                Spacer()
                if eco.suggestions.count > 6 {
                    Button(showAllSuggestions ? "Thu gọn" : "Xem cả \(eco.suggestions.count)") { showAllSuggestions.toggle() }
                        .buttonStyle(.plain).font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentBlue).pointerCursor()
                }
            }
            ForEach(list) { s in
                HStack(alignment: .top, spacing: 9) {
                    Circle().fill(color(s.level)).frame(width: 7, height: 7).padding(.top, 5)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.title).font(.system(size: 13, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                        Text(s.detail).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                    }
                    Spacer()
                    if let id = s.labProjectId {
                        Button("Mở") { open(id, s.id.hasPrefix("waiting") ? .improvement : (s.id.hasPrefix("idle") ? .operate : .overview)) }
                            .buttonStyle(LiquidGlassButtonStyle())
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14, highlighted: eco.suggestions.contains { $0.level == .act })
    }

    private func color(_ level: TodaySuggestion.Level) -> Color {
        switch level {
        case .act: return LiquidPalette.accentCoral
        case .tidy: return LiquidPalette.accentAmber
        case .info: return LiquidPalette.accentBlue
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ list: [PortfolioEntry]) -> some View {
        if !list.isEmpty {
            Text("\(title) · \(list.count)").font(.system(size: 10.5, weight: .semibold)).tracking(0.8)
                .foregroundColor(LiquidPalette.textMuted(scheme)).padding(.top, 4)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 290, maximum: 420), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                ForEach(Array(list.enumerated()), id: \.element.id) { index, entry in
                    card(entry).editable("home.projectCard", "Thẻ project").appearAnimation(index: index)
                }
            }
        }
    }

    private func card(_ e: PortfolioEntry) -> some View {
        let status = eco.runtime[e.path]
        let running = status?.isRunning == true
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                ProjectIconView(project: Project(id: e.path, name: e.name, repoPath: e.path), size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.name).font(.system(size: 14.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme)).lineLimit(1)
                    HStack(spacing: 5) {
                        Image(systemName: e.kind.icon).font(.system(size: 10))
                        Text(e.kind.label).font(.system(size: 11.5))
                    }
                    .foregroundColor(LiquidPalette.textSecondary(scheme))
                }
                Spacer()
                LiquidPill(text: running ? "Đang chạy" : e.stage.label,
                           dotColor: running ? LiquidPalette.accentEmerald : LiquidPalette.textMuted(scheme),
                           tint: running ? LiquidPalette.accentEmerald : LiquidPalette.accentBlue, filled: running)
            }

            VStack(alignment: .leading, spacing: 3) {
                fact("clock", e.hasGit ? "Commit cuối \(relative(e.lastCommit)) · \(e.branch.isEmpty ? "?" : e.branch)" : "Chưa có git", warn: !e.hasGit)
                if let hub = e.devHub, let b = hub.portBlock {
                    let up = Set(status?.listening ?? [])
                    let ports = hub.services.compactMap(\.localPort).map { up.contains($0) ? "\($0)●" : "\($0)" }.joined(separator: " ")
                    fact("network", "Cổng \(b.lowerBound)–\(b.upperBound)\(ports.isEmpty ? "" : " · \(ports)")")
                } else if e.kind.hasServer {
                    fact("network", "Chưa có khối cổng trong Dev Hub", warn: true)
                }
                if e.dirtyFiles > 0 || e.unpushed > 0 || (e.hasGit && e.remote.isEmpty) {
                    fact("exclamationmark.triangle",
                         [e.dirtyFiles > 0 ? "\(e.dirtyFiles) file chưa commit" : nil, e.unpushed > 0 ? "\(e.unpushed) commit chưa push" : nil,
                          e.hasGit && e.remote.isEmpty ? "chưa nối remote" : nil].compactMap { $0 }.joined(separator: " · "),
                         warn: e.dirtyFiles >= 10 || e.remote.isEmpty)
                }
            }

            HStack(spacing: 6) {
                if let id = e.labProjectId {
                    Button("Mở") { open(id, .overview) }.buttonStyle(LiquidGlassButtonStyle(prominent: true))
                    Button("Vận hành") { open(id, .operate) }.buttonStyle(LiquidGlassButtonStyle())
                    if let plan = eco.ideas.plan(forProject: id) {
                        Button { openRoom(plan.id) } label: {
                            Label("Kế hoạch \(plan.blueprint.doneTaskCount)/\(plan.blueprint.taskCount)", systemImage: "checklist")
                        }
                        .buttonStyle(LiquidGlassButtonStyle(tint: LiquidPalette.accentEmerald))
                        .help("Checklist theo kế hoạch đã chốt ở Phòng ý tưởng")
                    }
                    let waiting = store.inboxItems.filter { $0.projectId == id }.count
                    if waiting > 0 {
                        Button("\(waiting) chờ duyệt") { open(id, .improvement) }.buttonStyle(LiquidGlassButtonStyle(tint: LiquidPalette.accentCoral))
                    }
                } else {
                    Button("Theo dõi") { if let p = eco.track(e) { open(p.id, .overview) } }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: e.stage != .dormant))
                        .help("Thêm vào My Lab: sức khỏe, hồ sơ, vận hành, Lab cải tiến")
                }
                Spacer()
                Menu {
                    Button("Mở VS Code") { GitInspector.openInVSCode(path: e.path) }
                    Button("Mở Terminal") { GitInspector.openInTerminal(path: e.path) }
                    if let port = e.devHub?.webPort, running, let url = URL(string: "http://127.0.0.1:\(port)/") {
                        Button("Mở trong trình duyệt (\(port))") { NSWorkspace.shared.open(url) }
                    }
                    Divider()
                    if e.stage == .archived {
                        Button("Bỏ lưu trữ") { eco.setArchived(e.path, false) }
                    } else {
                        Button("Lưu trữ (ẩn khỏi việc hôm nay)") { eco.setArchived(e.path, true) }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).frame(width: 28)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14)
        .opacity(e.stage == .archived ? 0.65 : 1)
    }

    private func fact(_ icon: String, _ text: String, warn: Bool = false) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 10)).frame(width: 13)
            Text(text).font(.system(size: 11.5)).lineLimit(1)
        }
        .foregroundColor(warn ? LiquidPalette.accentAmber : LiquidPalette.textSecondary(scheme))
    }

    private func relative(_ date: Date?) -> String {
        guard let date else { return "chưa có" }
        let days = Int(Date().timeIntervalSince(date) / 86_400)
        if days <= 0 { return "hôm nay" }
        if days == 1 { return "hôm qua" }
        return days < 60 ? "\(days) ngày trước" : "\(days / 30) tháng trước"
    }

    /// «Phòng ý tưởng»: a new draft (nil) or one saved earlier.
    private func openRoom(_ id: String?) {
        if let id { eco.ideas.open(id) } else { eco.ideas.draft = nil }
        showNewProject = true
    }

    private func open(_ projectId: String, _ destination: SidebarDestination) {
        store.selectProject(projectId)
        store.destination = destination
    }
}


/// Drafts still being talked over in «Phòng ý tưởng», so an idea left for later is one click away.
struct IdeaDraftsSection: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var room: IdeaRoomStore
    let open: (String) -> Void

    var body: some View {
        let list = room.openDrafts
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("ĐANG BÀN Ý TƯỞNG · \(list.count)").font(.system(size: 10.5, weight: .semibold)).tracking(0.8)
                    .foregroundColor(LiquidPalette.textMuted(scheme))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 290, maximum: 420), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, d in card(d).appearAnimation(index: i) }
                }
            }
        }
    }

    private func card(_ d: IdeaDraft) -> some View {
        let s = d.blueprint.settled
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Image(systemName: "lightbulb.max").font(.system(size: 18)).foregroundColor(LiquidPalette.accentAmber).frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(LiquidPalette.accentAmber.opacity(0.14)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(d.displayName).font(.system(size: 14, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme)).lineLimit(1)
                    Text(d.idea.isEmpty ? "Chưa viết ý tưởng" : d.idea).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme)).lineLimit(2)
                }
                Spacer()
                if room.busy && room.draft?.id == d.id { PulsingDot(color: LiquidPalette.accentBlue, size: 6) }
            }
            HStack(spacing: 8) {
                Text(d.stage == .finalize ? "Đang chốt" : (d.messages.isEmpty ? "Chưa bàn" : "\(d.messages.count) lượt · chốt \(s.done)/\(s.total)"))
                    .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                Spacer()
                Button("Bàn tiếp") { open(d.id) }.buttonStyle(LiquidGlassButtonStyle(prominent: true))
                Menu {
                    Button("Xoá nháp", role: .destructive) { withAnimation { room.delete(d.id) } }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).frame(width: 28)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14)
    }
}
