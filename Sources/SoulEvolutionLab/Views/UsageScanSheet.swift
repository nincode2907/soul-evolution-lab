import SoulLabKit
import SwiftUI

/// «Quét dữ liệu sử dụng»: what the owner really asked Soul and what Soul really answered over a period, read through the
/// read-only account. A click on a message leaves it out of the review round; «Xem đủ» opens everything Soul did for it.
/// The review round judges the quality of every message kept, then proposes tickets with expectations to re-test.
struct UsageScanSheet: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: LabStore

    enum Period: String, CaseIterable, Identifiable {
        case today = "Hôm nay", week = "7 ngày", twoWeeks = "14 ngày", month = "30 ngày", custom = "Tự chọn"
        var id: String { rawValue }
    }

    enum TurnFilter: String, CaseIterable, Identifiable {
        case all = "Tất cả", issues = "Có vấn đề", failed = "Lỗi", slow = "Chậm", memory = "Ký ức bị từ chối", excluded = "Đã loại"
        var id: String { rawValue }
    }

    @State private var period: Period = .week
    @State private var customFrom = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
    @State private var customTo = Date()
    @State private var filter: TurnFilter = .all
    @State private var reviewProvider: WorkerProvider = .claude
    @State private var reviewModel = "claude-sonnet-5-5"
    @State private var reviewEffort: WorkerEffort = .medium
    @State private var showDigest = false
    @State private var digestSeen = false
    @State private var picked: Set<String> = []
    @State private var detailTurn: UsageTurn?

    private var range: (from: Date, to: Date) {
        let cal = Calendar.current
        let now = Date()
        switch period {
        case .today: return (cal.startOfDay(for: now), now)
        case .week: return (cal.date(byAdding: .day, value: -7, to: now) ?? now, now)
        case .twoWeeks: return (cal.date(byAdding: .day, value: -14, to: now) ?? now, now)
        case .month: return (cal.date(byAdding: .day, value: -30, to: now) ?? now, now)
        case .custom: return (cal.startOfDay(for: customFrom), cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: customTo)) ?? customTo)
        }
    }

    var body: some View { sheetBody.tweakablePopup("usage-scan", "Cả hộp review sử dụng") }


    @ViewBuilder private var sheetBody: some View {
        ZStack {
            LiquidCanvasBackground()
            VStack(alignment: .leading, spacing: 14) {
                header
                periodBar
                if store.scanning || (store.usageScan == nil && store.scanStep >= 0) {
                    scanningView
                } else if let err = store.scanError {
                    errorView(err)
                } else if let scan = store.usageScan {
                    ScrollView(showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 14) {
                            summary(scan)
                            reviewSection(scan)
                            turnList(scan)
                        }
                        .padding(.trailing, 6)
                    }
                } else {
                    idleView
                }
            }
            .padding(22)

            if let t = detailTurn {
                TurnDetailOverlay(turn: t, close: { withAnimation(.easeOut(duration: 0.18)) { detailTurn = nil } })
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .zIndex(10)
            }
        }
        .frame(width: 1080, height: 800)
        .onAppear {
            reviewProvider = store.defaultProposerProvider
            reviewModel = store.defaultProposerModel
            reviewEffort = store.defaultProposerEffort
        }
    }

    // MARK: Header and period

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Quét dữ liệu sử dụng thật")
                    .font(.system(size: 22, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                Text("Đọc qua tài khoản chỉ đọc: sếp nhắn gì, Soul làm gì và trả lời gì. Bấm vào một tin nhắn để loại nó khỏi vòng nhận xét; “Xem đủ” để mở chi tiết.")
                    .font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
            }
            Spacer()
            Button("Đóng") { dismiss() }.buttonStyle(LiquidGlassButtonStyle())
        }
    }

    private var periodBar: some View {
        HStack(spacing: 10) {
            Picker("", selection: $period) {
                ForEach(Period.allCases) { p in Text(p.rawValue).tag(p) }
            }
            .pickerStyle(.segmented)
            .frame(width: 420)
            if period == .custom {
                DatePicker("Từ", selection: $customFrom, displayedComponents: .date).labelsHidden().frame(width: 120)
                Text("→").foregroundColor(LiquidPalette.textMuted(scheme))
                DatePicker("Đến", selection: $customTo, in: customFrom..., displayedComponents: .date).labelsHidden().frame(width: 120)
            }
            Spacer()
            Button {
                picked = []
                digestSeen = false
                store.startUsageScan(from: range.from, to: range.to)
            } label: {
                Label(store.usageScan == nil ? "Quét" : "Quét lại", systemImage: "dot.radiowaves.left.and.right")
            }
            .buttonStyle(LiquidGlassButtonStyle(prominent: true))
            .disabled(store.scanning)
        }
    }

    // MARK: States

    private var idleView: some View {
        VStack(spacing: 14) {
            Spacer()
            RadarView(active: false).frame(width: 190, height: 190)
            Text("Chọn khoảng thời gian rồi bấm Quét.")
                .font(.system(size: 13.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var scanningView: some View {
        HStack(spacing: 48) {
            Spacer()
            RadarView(active: true).frame(width: 250, height: 250)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(SoulMySQLClient.scanSteps.enumerated()), id: \.offset) { i, title in
                    let done = i < store.scanStep, current = i == store.scanStep
                    HStack(spacing: 10) {
                        ZStack {
                            Circle().fill(done ? LiquidPalette.accentEmerald : (current ? LiquidPalette.accentBlue : LiquidPalette.textMuted(scheme).opacity(0.25)))
                                .frame(width: 20, height: 20)
                            if done {
                                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundColor(.white)
                            } else if current {
                                ProgressView().controlSize(.mini).tint(.white)
                            }
                        }
                        Text(title)
                            .font(.system(size: 14, weight: current ? .semibold : .regular))
                            .foregroundColor(done || current ? LiquidPalette.textPrimary(scheme) : LiquidPalette.textMuted(scheme))
                    }
                    .animation(.easeInOut(duration: 0.3), value: store.scanStep)
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorView(_ err: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Chưa quét được", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .bold)).foregroundColor(LiquidPalette.accentCoral)
            Text(err).font(.system(size: 13)).foregroundColor(LiquidPalette.textPrimary(scheme)).textSelection(.enabled)
            Text("Cần Soul đang chạy (Docker) và tài khoản chỉ đọc. Vào Cài đặt → “Tạo tài khoản chỉ đọc” / “Kiểm tra từng bước”.")
                .font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
            Button("Mở Cài đặt") { dismiss(); store.destination = .settings }.buttonStyle(LiquidGlassButtonStyle(prominent: true))
            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14)
    }

    // MARK: Results

    private func kept(_ scan: UsageScan) -> [UsageTurn] { scan.turns.filter { !store.excludedTurns.contains($0.id) } }

    private func summary(_ scan: UsageScan) -> some View {
        let keptCount = kept(scan).count
        return VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 10) {
                LiquidKPICard(label: "Lượt chat", value: "\(scan.turns.count)", subtitle: "\(scan.issues.count) có cờ vấn đề")
                LiquidKPICard(label: "Thành công", value: String(format: "%.1f%%", scan.successRate), subtitle: "\(scan.failedCount) lỗi",
                              valueColor: scan.successRate >= 98 ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral)
                LiquidKPICard(label: "Chậm ≥30s", value: "\(scan.slowCount)", subtitle: "p50 \(scan.p50Ms / 1000)s · p95 \(scan.p95Ms / 1000)s")
                LiquidKPICard(label: "Đề xuất ký ức", value: "\(scan.memoryProposedCount)", subtitle: "\(scan.memoryRejectedCount) bị từ chối")
                LiquidKPICard(label: "Công cụ", value: "\(scan.toolCounts.values.reduce(0, +))", subtitle: "\(scan.toolCounts.count) loại")
                LiquidKPICard(label: "Gửi nhận xét", value: "\(keptCount)", subtitle: "đã loại \(scan.turns.count - keptCount)",
                              valueColor: keptCount > 0 ? LiquidPalette.accentEmerald : LiquidPalette.accentAmber)
            }
            if !scan.toolCounts.isEmpty {
                HStack(spacing: 6) {
                    ForEach(scan.toolCounts.sorted { $0.value > $1.value }.prefix(8), id: \.key) { k, v in
                        LiquidPill(text: "\(k) · \(v)", tint: LiquidPalette.accentBlue)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func reviewSection(_ scan: UsageScan) -> some View {
        let keptCount = kept(scan).count
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("VÒNG NHẬN XÉT CẢI TIẾN")
                    .font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                Spacer()
                LiquidPill(text: "Gửi \(keptCount) lượt · AI nhận xét cả cách trả lời và chất lượng", dotColor: LiquidPalette.accentBlue)
            }
            if let review = store.usageReview {
                reviewResult(review, scan: scan)
            } else {
                HStack(alignment: .top, spacing: 10) {
                    ModelPickerRow(provider: $reviewProvider, model: $reviewModel, effort: $reviewEffort, providerWidth: 96, modelWidth: 200, effortWidth: 96, remember: "usage.review")
                    Button(showDigest ? "Ẩn gói gửi đi" : "Xem gói gửi đi") { showDigest.toggle(); digestSeen = true }
                        .buttonStyle(LiquidGlassButtonStyle())
                    Button {
                        store.runUsageReview(scan: scan, digest: scan.digest(excluding: store.excludedTurns), provider: reviewProvider, model: reviewModel,
                                             effort: reviewProvider == .agy ? nil : reviewEffort)
                    } label: {
                        Label(store.usageReviewRunning ? "Đang nhận xét…" : "Chạy vòng nhận xét cải tiến", systemImage: "sparkles")
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                    .disabled(keptCount == 0 || !digestSeen || store.usageReviewRunning || store.isBusy || store.isStopped)
                    .help(!digestSeen ? "Xem gói gửi đi trước khi gửi" : "Gửi gói này tới model đã chọn (chỉ đọc), nhận nhận xét và đề xuất")
                    Spacer()
                }
                if !digestSeen {
                    Text("Bắt buộc xem gói gửi đi trước: thống kê và từng lượt chat còn giữ, theo thời gian (đã che khoá, token, mật khẩu).")
                        .font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentAmber)
                }
                if showDigest {
                    ScrollView {
                        Text(scan.digest(excluding: store.excludedTurns))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(LiquidPalette.textPrimary(scheme))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(height: 220)
                    .padding(8)
                    .liquidGlassCard(cornerRadius: 10)
                }
            }
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 14)
    }

    private func reviewResult(_ review: UsageReviewResult, scan: UsageScan) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !review.commentary.isEmpty {
                MarkdownDocument(review.commentary, baseSize: 12.5)
            }
            if review.proposals.isEmpty {
                Text("Không đọc được danh sách đề xuất. Toàn văn:").font(.system(size: 12)).foregroundColor(LiquidPalette.accentAmber)
                MarkdownDocument(review.raw, baseSize: 12)
            }
            ForEach(review.proposals) { p in
                HStack(alignment: .top, spacing: 10) {
                    Toggle("", isOn: Binding(get: { picked.contains(p.title) }, set: { if $0 { picked.insert(p.title) } else { picked.remove(p.title) } }))
                        .toggleStyle(.checkbox).labelsHidden()
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            if picked.count > 1, let n = review.proposals.filter({ picked.contains($0.title) }).firstIndex(where: { $0.title == p.title }) {
                                Text("V\(n + 1)").font(.system(size: 11, weight: .heavy, design: .rounded)).foregroundColor(.white)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(RoundedRectangle(cornerRadius: 5).fill(LiquidPalette.accentEmerald))
                                    .help("Số thứ tự của vấn đề này trong ticket gộp")
                            }
                            Text(p.title).font(.system(size: 13.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                            LiquidPill(text: p.itemKind.label, tint: LiquidPalette.accentBlue)
                            if !p.gate.isEmpty { LiquidPill(text: p.gate, tint: LiquidPalette.accentAmber) }
                            if !p.evidence.isEmpty { LiquidPill(text: "lượt " + p.evidence.map { "\($0)" }.joined(separator: ", "), tint: LiquidPalette.accentEmerald) }
                        }
                        MarkdownText("**Vấn đề:** \(p.problem)").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        MarkdownText("**Hướng sửa:** \(p.fix)").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        if !p.expectations.isEmpty {
                            Text("Kỳ vọng (test lại sau khi sửa):").font(.system(size: 12, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                            ForEach(p.expectations, id: \.self) { e in
                                MarkdownText("• \(e)").font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
                            }
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .liquidGlassCard(cornerRadius: 10)
            }
            HStack {
                if !review.proposals.isEmpty {
                    Button(picked.count == review.proposals.count ? "Bỏ chọn tất cả" : "Chọn tất cả") {
                        picked = picked.count == review.proposals.count ? [] : Set(review.proposals.map(\.title))
                    }
                    .buttonStyle(LiquidGlassButtonStyle())
                    Button {
                        store.createItems(from: review.proposals.filter { picked.contains($0.title) }, scan: scan)
                        dismiss()
                        store.destination = .improvement
                    } label: {
                        Label(picked.count > 1 ? "Gộp \(picked.count) vấn đề thành 1 ticket" : "Tạo ticket", systemImage: "square.stack.3d.up.fill")
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                    .disabled(picked.isEmpty)
                    .help("Một ticket, một worktree, một lần lập kế hoạch và đo cho mọi vấn đề đã chọn; mỗi vấn đề giữ kỳ vọng riêng")
                    Button("Tách riêng từng ticket") {
                        store.createItems(from: review.proposals.filter { picked.contains($0.title) }, scan: scan, separate: true)
                        dismiss()
                        store.destination = .improvement
                    }
                    .buttonStyle(LiquidGlassButtonStyle())
                    .disabled(picked.count < 2)
                    .help("Cách cũ: mỗi vấn đề một ticket và một worktree")
                }
                Spacer()
                Button("Chạy lại vòng nhận xét") { store.usageReview = nil; picked = [] }.buttonStyle(LiquidGlassButtonStyle())
            }
        }
    }

    private func turnList(_ scan: UsageScan) -> some View {
        let turns: [UsageTurn] = {
            switch filter {
            case .all: return scan.turns.reversed()
            case .issues: return scan.issues.reversed()
            case .failed: return scan.turns.filter(\.failed).reversed()
            case .slow: return scan.turns.filter(\.slow).reversed()
            case .memory: return scan.turns.filter(\.memoryRejected).reversed()
            case .excluded: return scan.turns.filter { store.excludedTurns.contains($0.id) }.reversed()
            }
        }()
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("TỪNG LƯỢT (\(turns.count))")
                    .font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                Button("Loại hết các lượt đang lọc") { store.setExcluded(turns.map(\.id), excluded: true) }
                    .buttonStyle(LiquidGlassButtonStyle()).controlSize(.small)
                    .disabled(turns.isEmpty || filter == .excluded)
                Button("Đưa lại tất cả") { store.setExcluded(scan.turns.map(\.id), excluded: false) }
                    .buttonStyle(LiquidGlassButtonStyle()).controlSize(.small)
                    .disabled(!scan.turns.contains { store.excludedTurns.contains($0.id) })
                Spacer()
                Picker("", selection: $filter) {
                    ForEach(TurnFilter.allCases) { f in Text(f.rawValue).tag(f) }
                }
                .pickerStyle(.segmented)
                .frame(width: 520)
            }
            if turns.isEmpty {
                Text("Không có lượt nào khớp bộ lọc.").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textMuted(scheme)).padding(8)
            }
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(turns.prefix(300)) { t in turnCard(t) }
            }
        }
    }

    /// A click anywhere on the card (but «Xem đủ») leaves the message out of the review round, or brings it back.
    /// Selecting text is a drag, not a click, so copying does not toggle it.
    private func turnCard(_ t: UsageTurn) -> some View {
        let out = store.excludedTurns.contains(t.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Lượt \(t.id)").font(.system(size: 11.5, weight: .semibold, design: .monospaced)).foregroundColor(LiquidPalette.accentBlue)
                Text([t.createdAt.map { AnswerCompareView.dateText($0) }, t.model, "\(t.elapsedMs / 1000)s"].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
                if out {
                    Text("ĐÃ LOẠI").font(.system(size: 10, weight: .bold)).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(LiquidPalette.textMuted(scheme).opacity(0.2))).foregroundColor(LiquidPalette.textSecondary(scheme))
                }
                ForEach(t.issueLabels, id: \.self) { l in LiquidPill(text: l, tint: LiquidPalette.accentCoral) }
                if !t.tools.isEmpty { LiquidPill(text: t.tools.joined(separator: ", "), tint: LiquidPalette.accentBlue) }
                Spacer()
                Button("Xem đủ") {
                    store.loadTurnDetail(t.id)
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { detailTurn = t }
                }
                .buttonStyle(LiquidGlassButtonStyle())
                .controlSize(.small)
            }
            HStack(alignment: .top, spacing: 6) {
                Text("Sếp:").font(.system(size: 12, weight: .semibold)).foregroundColor(LiquidPalette.textMuted(scheme)).frame(width: 36, alignment: .leading)
                Text(t.input).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary(scheme))
                    .lineLimit(2).textSelection(.enabled)
            }
            HStack(alignment: .top, spacing: 6) {
                Text("Soul:").font(.system(size: 12, weight: .semibold)).foregroundColor(LiquidPalette.accentBlue).frame(width: 36, alignment: .leading)
                MarkdownText(t.output.isEmpty ? "_(không trả lời)_" : t.output)
                    .font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary(scheme)).lineLimit(3)
                    .textSelection(.enabled)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 11)
        .opacity(out ? 0.42 : 1)
        .saturation(out ? 0 : 1)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { store.toggleExcluded(t.id) } }
        .help(out ? "Bấm để đưa lại vào vòng nhận xét" : "Bấm để loại khỏi vòng nhận xét")
    }
}

/// «Xem đủ»: the message enlarged in the middle; a click outside (or Esc) closes it.
struct TurnDetailOverlay: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    let turn: UsageTurn
    let close: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.38)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { close() }
            VStack(alignment: .leading, spacing: 0) {
                header
                Divider()
                ScrollView {
                    content.padding(18)
                }
            }
            .frame(width: 900, height: 660)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(scheme == .dark ? Color(white: 0.13) : Color(white: 0.985)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(LiquidPalette.accentBlue.opacity(0.25), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 30, y: 10)
        }
        .background(Button("") { close() }.keyboardShortcut(.cancelAction).opacity(0))
    }

    private var detail: TurnDetail? { store.turnDetails[turn.id] }

    private var headerLine: String {
        var parts: [String] = []
        if let at = turn.createdAt { parts.append(AnswerCompareView.dateText(at)) }
        parts.append(detail?.model ?? turn.model)
        parts.append("\(turn.elapsedMs / 1000)s")
        if let d = detail {
            if !d.path.isEmpty { parts.append("đường \(d.path)") }
            if d.totalCost > 0 { parts.append(d.totalCost.usdText) }
        }
        return parts.joined(separator: " · ")
    }

    private var header: some View {
        let out = store.excludedTurns.contains(turn.id)
        return HStack(spacing: 10) {
            Text("Lượt \(turn.id)").font(.system(size: 16, weight: .bold, design: .monospaced)).foregroundColor(LiquidPalette.accentBlue)
            Text(headerLine)
                .font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme))
            ForEach(turn.issueLabels, id: \.self) { l in LiquidPill(text: l, tint: LiquidPalette.accentCoral) }
            Spacer()
            Button(out ? "Đưa lại vào vòng nhận xét" : "Loại khỏi vòng nhận xét") { store.toggleExcluded(turn.id) }
                .buttonStyle(LiquidGlassButtonStyle(prominent: !out, tint: out ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral))
            Button { close() } label: { Image(systemName: "xmark") }.buttonStyle(LiquidGlassButtonStyle())
        }
        .padding(14)
    }

    @ViewBuilder
    private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let d = detail, !d.before.isEmpty {
                section("NGỮ CẢNH: CÁC LƯỢT TRƯỚC TRONG CÙNG HỘI THOẠI") {
                    ForEach(d.before) { c in contextRow(c) }
                }
            }
            section("SẾP GỬI") {
                Text(detail?.input ?? turn.input).font(.system(size: 14)).foregroundColor(LiquidPalette.textPrimary(scheme)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            section("SOUL LÀM GÌ") {
                if let d = detail {
                    steps(d)
                } else if let err = store.turnDetailErrors[turn.id] {
                    Text("Không đọc được chi tiết: \(err)").font(.system(size: 12.5)).foregroundColor(LiquidPalette.accentCoral)
                } else {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Đang đọc từ DB chỉ đọc…").font(.system(size: 12.5)) }
                }
            }
            section("SOUL TRẢ LỜI") {
                MarkdownDocument((detail?.output ?? turn.output).isEmpty ? "_(không trả lời)_" : (detail?.output ?? turn.output), baseSize: 13.5)
                if let d = detail, !d.error.isEmpty {
                    Text("Lỗi: \(d.error)").font(.system(size: 12)).foregroundColor(LiquidPalette.accentCoral)
                }
            }
            if let d = detail, !d.after.isEmpty {
                section("LƯỢT KẾ TIẾP") {
                    ForEach(d.after) { c in contextRow(c) }
                }
            }
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ body: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
            body()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 12)
    }

    private func contextRow(_ c: ContextTurn) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Lượt \(c.id)\(c.createdAt.map { " · \(AnswerCompareView.dateText($0))" } ?? "")").font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
            Text("Sếp: \(c.input)").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme)).lineLimit(3).textSelection(.enabled)
            MarkdownText("**Soul:** \(c.output)").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary(scheme)).lineLimit(4).textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func steps(_ d: TurnDetail) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if !d.timings.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "timer").foregroundColor(LiquidPalette.accentBlue)
                    Text(d.timings.map { "\($0.step) \(String(format: "%.1f", Double($0.ms) / 1000))s" }.joined(separator: " · "))
                        .font(.system(size: 11.5, design: .monospaced)).foregroundColor(LiquidPalette.textSecondary(scheme))
                }
            }
            ForEach(d.modelCalls) { m in
                stepRow(icon: "cpu", tint: LiquidPalette.accentBlue,
                        title: "Gọi model · \(m.purpose.isEmpty ? "?" : m.purpose)",
                        line: "\(m.model)\(m.effort.isEmpty ? "" : " · \(m.effort)") · \(m.promptTokens) vào (\(m.cachedTokens) cache) · \(m.completionTokens) ra · \(m.latencyMs / 1000)s\(m.cost > 0 ? " · \(m.cost.usdText)" : "")",
                        ok: m.status.isEmpty || m.status == "ok" || m.status == "success", error: m.error)
            }
            ForEach(d.tools) { t in
                stepRow(icon: "wrench.and.screwdriver.fill", tint: LiquidPalette.accentAmber,
                        title: "Công cụ · \(t.tool)\(t.round > 0 ? " (vòng \(t.round))" : "")",
                        line: "\(t.args)\(t.records > 0 ? " · \(t.records) kết quả" : "") · \(t.latencyMs) ms · \(t.status)",
                        ok: ["ok", "proposed", "duplicate"].contains(t.status), error: t.error)
            }
            ForEach(d.research) { r in
                stepRow(icon: "globe", tint: LiquidPalette.accentEmerald,
                        title: "Tra web · \(r.driver)",
                        line: "“\(r.query)”\(r.why.isEmpty ? "" : " — vì \(r.why)") · \(r.sources) nguồn · \(r.latencyMs / 1000)s · \(r.status)",
                        ok: r.status == "ok", error: r.error, extra: r.answer)
            }
            if d.modelCalls.isEmpty && d.tools.isEmpty && d.research.isEmpty {
                Text("DB không ghi bước nào cho lượt này.").font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
        }
    }

    private func stepRow(icon: String, tint: Color, title: String, line: String, ok: Bool, error: String, extra: String = "") -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: icon).font(.system(size: 13)).foregroundColor(tint).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                    if !ok { Text("lỗi").font(.system(size: 10.5, weight: .bold)).foregroundColor(LiquidPalette.accentCoral) }
                }
                Text(line).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme)).textSelection(.enabled)
                if !error.isEmpty { Text(error).font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentCoral) }
                if !extra.isEmpty { Text(extra).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme)).lineLimit(4).textSelection(.enabled) }
            }
        }
    }
}

/// The radar of the scan: rings, a rotating beam and a pulse, and — while scanning — small icons (a message, the bot, a chip,
/// a tool, a memory, the database) popping up at random spots inside it and fading out. A fast scan shows only a few.
struct RadarView: View {
    let active: Bool
    @State private var angle: Double = 0
    @State private var pulse = false
    @State private var blips: [Blip] = []

    struct Blip: Identifiable {
        let id = UUID()
        let symbol: String
        let emoji: Bool
        let x: CGFloat
        let y: CGFloat
    }

    private static let symbols: [(String, Bool)] = [
        ("message.fill", false), ("🤖", true), ("cpu", false), ("bubble.left.and.bubble.right.fill", false),
        ("wrench.and.screwdriver.fill", false), ("brain", false), ("cylinder.split.1x2.fill", false), ("🤖", true),
    ]

    private let timer = Timer.publish(every: 0.45, on: .main, in: .common).autoconnect()

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                ForEach(0..<3) { i in
                    Circle()
                        .stroke(LiquidPalette.accentBlue.opacity(0.25 - Double(i) * 0.06), lineWidth: 1.2)
                        .scaleEffect(CGFloat(1 - Double(i) * 0.28))
                }
                if active {
                    Circle()
                        .stroke(LiquidPalette.accentBlue.opacity(pulse ? 0 : 0.5), lineWidth: 2)
                        .scaleEffect(pulse ? 1.05 : 0.15)
                        .animation(.easeOut(duration: 1.6).repeatForever(autoreverses: false), value: pulse)
                    Circle()
                        .fill(AngularGradient(
                            gradient: Gradient(colors: [LiquidPalette.accentBlue.opacity(0.55), LiquidPalette.accentBlue.opacity(0.0)]),
                            center: .center, startAngle: .degrees(0), endAngle: .degrees(90)
                        ))
                        .rotationEffect(.degrees(angle))
                        .animation(.linear(duration: 1.8).repeatForever(autoreverses: false), value: angle)
                }
                ForEach(blips) { b in
                    Group {
                        if b.emoji {
                            Text(b.symbol).font(.system(size: side * 0.09))
                        } else {
                            Image(systemName: b.symbol)
                                .font(.system(size: side * 0.075, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(side * 0.03)
                                .background(Circle().fill(LiquidPalette.accentBlue.opacity(0.85)))
                        }
                    }
                    .shadow(color: LiquidPalette.accentBlue.opacity(0.6), radius: 6)
                    .offset(x: b.x * side / 2, y: b.y * side / 2)
                    .transition(.scale(scale: 0.2).combined(with: .opacity))
                }
                Circle().fill(LiquidPalette.accentBlue).frame(width: 10, height: 10)
            }
            .frame(width: side, height: side)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .onAppear {
            guard active else { return }
            angle = 360
            pulse = true
        }
        .onChange(of: active) { on in
            angle = on ? 360 : 0
            pulse = on
            if !on { blips = [] }
        }
        .onReceive(timer) { _ in
            guard active else { return }
            // A random spot inside the inner part of the radar (polar, so it stays inside the circle).
            let r = CGFloat.random(in: 0.25...0.78), a = CGFloat.random(in: 0..<(2 * .pi))
            let pick = Self.symbols.randomElement()!
            let blip = Blip(symbol: pick.0, emoji: pick.1, x: r * cos(a), y: r * sin(a))
            withAnimation(.spring(response: 0.35, dampingFraction: 0.55)) { blips.append(blip) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                withAnimation(.easeOut(duration: 0.4)) { blips.removeAll { $0.id == blip.id } }
            }
        }
    }
}
