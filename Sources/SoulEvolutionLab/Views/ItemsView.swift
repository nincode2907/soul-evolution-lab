import SoulLabKit
import SwiftUI

struct ItemsView: View {
    @EnvironmentObject var store: LabStore
    @State private var selectedItemId: Int64?
    @State private var searchText = ""
    @State private var showCreateSheet = false
    @State private var showPlanRoom = false

    @State private var newTitle = ""
    @State private var newSummary = ""
    @State private var newKind: ItemKind = .fix

    @State private var execProvider: WorkerProvider = .claude
    @State private var execModel: String = "sonnet"

    private var filteredItems: [ImprovementItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return store.selectedProjectItems }
        return store.selectedProjectItems.filter {
            $0.title.lowercased().contains(q) || "#\($0.id)".contains(q) || $0.state.label.lowercased().contains(q)
        }
    }

    private var selectedItem: ImprovementItem? {
        filteredItems.first { $0.id == selectedItemId } ?? filteredItems.first
    }

    var body: some View {
        HStack(spacing: 0) {
            // Left column: search + Liquid Glass rows
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Mục cải tiến")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(LiquidPalette.textPrimary)
                    Spacer()
                    Button {
                        showCreateSheet = true
                    } label: {
                        Label("Tạo mục", systemImage: "plus")
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                }

                LiquidSearchField(placeholder: "Tìm theo mã hoặc tiêu đề...", text: $searchText)

                if filteredItems.isEmpty {
                    VStack(spacing: 8) {
                        Text("Chưa có mục cải tiến nào")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(LiquidPalette.textPrimary)
                        Text("Bấm 'Tạo mục' hoặc chọn lượt lỗi ở tab Bằng chứng.")
                            .font(.system(size: 12))
                            .foregroundColor(LiquidPalette.textMuted)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 8) {
                            ForEach(filteredItems) { item in
                                let active = item.id == selectedItem?.id
                                Button {
                                    selectedItemId = item.id
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text("ITEM-\(item.id)")
                                                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                                .foregroundColor(LiquidPalette.accentBlue)
                                            Spacer()
                                            statePill(item.state)
                                        }
                                        Text(item.title)
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundColor(LiquidPalette.textPrimary)
                                            .lineLimit(2)
                                        Text(item.kind.label)
                                            .font(.system(size: 11))
                                            .foregroundColor(LiquidPalette.textMuted)
                                    }
                                    .padding(12)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .liquidGlassCard(cornerRadius: 13, highlighted: active)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(20)
            .frame(width: 310)

            Divider().overlay(Color.white.opacity(0.08))

            // Right inspector
            if let item = selectedItem {
                itemDetail(item)
            } else {
                Text("Chọn một mục cải tiến để xem chi tiết.")
                    .foregroundColor(LiquidPalette.textMuted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sheet(isPresented: $showCreateSheet) {
            createItemSheet.preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showPlanRoom) {
            if let item = selectedItem {
                PlanRoomSheet(item: item)
                    .environmentObject(store)
                    .preferredColorScheme(.dark)
            }
        }
    }

    private func itemDetail(_ item: ImprovementItem) -> some View {
        let plan = try? store.db.latestPlan(itemId: item.id)
        let card = try? store.db.latestResultCard(itemId: item.id)
        let evidence = (try? store.db.listEvidence(itemId: item.id)) ?? []
        let events = (try? store.db.listItemEvents(itemId: item.id)) ?? []

        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            LiquidPill(text: "ITEM-\(item.id)", tint: LiquidPalette.accentBlue, filled: true)
                            statePill(item.state)
                            if let branch = item.branch {
                                LiquidPill(text: branch, tint: LiquidPalette.textSecondary)
                            }
                        }
                        Text(item.title)
                            .font(.system(size: 24, weight: .bold))
                            .foregroundColor(LiquidPalette.textPrimary)
                    }
                    Spacer()
                    if let wt = item.worktreePath {
                        HStack(spacing: 6) {
                            Button("VS Code") { GitInspector.openInVSCode(path: wt) }.buttonStyle(LiquidGlassButtonStyle())
                            Button("Terminal") { GitInspector.openInTerminal(path: wt) }.buttonStyle(LiquidGlassButtonStyle())
                        }
                    }
                }

                if !item.summary.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("MÔ TẢ").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted)
                        Text(item.summary).font(.system(size: 13)).foregroundColor(LiquidPalette.textSecondary).textSelection(.enabled)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .liquidGlassCard(cornerRadius: 14)
                }

                // Owner Action Bar
                VStack(alignment: .leading, spacing: 10) {
                    Text("HÀNH ĐỘNG").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted)

                    if item.state == .draft || item.state == .failed || item.state == .planReady {
                        HStack(spacing: 10) {
                            Button {
                                showPlanRoom = true
                            } label: {
                                Label(plan == nil ? "Mở Phòng kế hoạch" : "Lập lại kế hoạch", systemImage: "sparkles")
                            }
                            .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                            .disabled(store.isBusy || store.isStopped)

                            if item.state == .planReady, let plan {
                                Button {
                                    store.approvePlan(item: item, plan: plan)
                                } label: {
                                    Label("Duyệt kế hoạch v\(plan.version)", systemImage: "checkmark.seal.fill")
                                }
                                .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                            }
                            Spacer()
                        }
                    }

                    if item.state == .planApproved, let plan {
                        HStack(spacing: 10) {
                            Picker("Provider", selection: $execProvider) {
                                ForEach(WorkerProvider.allCases) { p in Text(p.displayName).tag(p) }
                            }
                            .labelsHidden()
                            .frame(width: 170)
                            TextField("Model", text: $execModel).frame(width: 150).textFieldStyle(.roundedBorder)
                            Button {
                                store.executeItemAsync(item: item, plan: plan, provider: execProvider, model: execModel)
                            } label: {
                                Label("Chạy trong worktree & Đo kiểm", systemImage: "play.fill")
                            }
                            .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                            .disabled(store.isBusy || store.isStopped)
                            Spacer()
                        }
                    }

                    if item.state == .resultReady, let card {
                        HStack(spacing: 10) {
                            Button {
                                store.mergeItem(item: item, card: card)
                            } label: {
                                Label("Merge vào \(store.selectedProject?.defaultBranch ?? "main")", systemImage: "arrow.triangle.merge")
                            }
                            .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                            .disabled(card.verdict != "offer")

                            Button {
                                store.discardItem(item: item, card: card)
                            } label: {
                                Label("Discard & Xoá worktree", systemImage: "trash")
                            }
                            .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentCoral))
                            Spacer()
                        }
                    }
                }
                .padding(14)
                .liquidGlassCard(cornerRadius: 14)

                if let plan {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("THẺ KẾ HOẠCH v\(plan.version) (\(plan.mode.label.uppercased()))")
                                .font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted)
                            Spacer()
                            Text("SHA \(String(plan.cardHash.prefix(12))) · Trần \(formatTokens(plan.tokenCap))")
                                .font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textMuted)
                        }
                        Text(plan.cardText)
                            .font(.system(size: 13))
                            .foregroundColor(LiquidPalette.textPrimary)
                            .textSelection(.enabled)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .liquidGlassCard(cornerRadius: 14)
                }

                if let card {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("THẺ KẾT QUẢ").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted)
                            Spacer()
                            LiquidPill(
                                text: card.verdict.uppercased(),
                                dotColor: card.verdict == "offer" ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral,
                                tint: card.verdict == "offer" ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral,
                                filled: true
                            )
                        }
                        if !card.reasons.isEmpty {
                            Text("Lý do: \(card.reasons)").font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.accentCoral)
                        }
                        Text(card.verifySummary).font(.system(size: 12, design: .monospaced)).foregroundColor(LiquidPalette.textSecondary)
                        Text(card.diffStat).font(.system(size: 11.5, design: .monospaced)).foregroundColor(LiquidPalette.textPrimary).textSelection(.enabled)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .liquidGlassCard(cornerRadius: 14)
                }

                if !evidence.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("BẰNG CHỨNG ĐÍNH KÈM (\(evidence.count))")
                            .font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted)
                        ForEach(evidence) { ev in
                            Text("[\(ev.ref)] \(ev.snapshotText)")
                                .font(.system(size: 12))
                                .foregroundColor(LiquidPalette.textSecondary)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .liquidGlassCard(cornerRadius: 14)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("LỊCH SỬ TRẠNG THÁI (APPEND-ONLY · \(events.count))")
                        .font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted)
                    ForEach(events) { ev in
                        HStack(spacing: 8) {
                            Text("\(ev.fromState) → \(ev.toState)")
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                .foregroundColor(LiquidPalette.accentBlue)
                            Text("[\(ev.actor)]").font(.system(size: 11)).foregroundColor(LiquidPalette.accentAmber)
                            Text(ev.note).font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary)
                            Spacer()
                            Text(String(ev.at.prefix(19))).font(.system(size: 10.5, design: .monospaced)).foregroundColor(LiquidPalette.textMuted)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .liquidGlassCard(cornerRadius: 14)
            }
            .padding(22)
        }
    }

    private var createItemSheet: some View {
        ZStack {
            LiquidCanvasBackground()
            VStack(alignment: .leading, spacing: 14) {
                Text("Tạo mục cải tiến mới").font(.system(size: 20, weight: .bold)).foregroundColor(LiquidPalette.textPrimary)
                TextField("Tiêu đề ngắn gọn:", text: $newTitle).textFieldStyle(.roundedBorder)
                Picker("Loại:", selection: $newKind) {
                    ForEach(ItemKind.allCases) { k in Text(k.label).tag(k) }
                }
                Text("Mô tả vấn đề / mục tiêu:").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary)
                TextEditor(text: $newSummary)
                    .frame(minHeight: 110)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .liquidGlassCard(cornerRadius: 10)
                HStack {
                    Spacer()
                    Button("Huỷ") { showCreateSheet = false }.buttonStyle(LiquidGlassButtonStyle())
                    Button("Tạo mục") {
                        if let created = store.createItem(title: newTitle, summary: newSummary, kind: newKind) {
                            selectedItemId = created.id
                        }
                        newTitle = ""
                        newSummary = ""
                        showCreateSheet = false
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                    .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(24)
        }
        .frame(width: 520, height: 340)
    }

    private func statePill(_ state: ItemState) -> some View {
        let color: Color = {
            if state.needsOwnerAttention { return LiquidPalette.accentAmber }
            if state == .merged { return LiquidPalette.accentEmerald }
            if state == .failed || state == .pausedLimit { return LiquidPalette.accentCoral }
            if state.isActive { return LiquidPalette.accentBlue }
            return LiquidPalette.textSecondary
        }()
        return LiquidPill(text: state.label, dotColor: color, tint: color, filled: state.needsOwnerAttention)
    }
}
