import SoulLabKit
import SwiftUI

/// «Quét dữ liệu sử dụng»: what the owner really asked Soul and what Soul really answered over a period, read through the
/// read-only account. When there is enough, the owner can run a review round: one model reads the digest (seen first) and
/// proposes improvement items, which become items of the current round when ticked.
struct UsageScanSheet: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: LabStore

    enum Period: String, CaseIterable, Identifiable {
        case today = "Hôm nay", week = "7 ngày", twoWeeks = "14 ngày", month = "30 ngày", custom = "Tự chọn"
        var id: String { rawValue }
    }

    enum TurnFilter: String, CaseIterable, Identifiable {
        case all = "Tất cả", issues = "Có vấn đề", failed = "Lỗi", slow = "Chậm", memory = "Ký ức bị từ chối"
        var id: String { rawValue }
    }

    @State private var period: Period = .week
    @State private var customFrom = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
    @State private var customTo = Date()
    @State private var filter: TurnFilter = .issues
    @State private var expanded: Set<Int64> = []
    @State private var reviewProvider: WorkerProvider = .claude
    @State private var reviewModel = "claude-sonnet-5-5"
    @State private var reviewEffort: WorkerEffort = .medium
    @State private var showDigest = false
    @State private var digestSeen = false
    @State private var picked: Set<String> = []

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

    var body: some View {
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
        }
        .frame(width: 1040, height: 780)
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
                Text("Đọc qua tài khoản chỉ đọc: sếp nhắn gì, Soul trả lời gì, lượt nào lỗi, chậm, công cụ lỗi hay ký ức bị từ chối. Chỉ hiện trên máy này.")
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
            ScanIconsView(step: -1, active: false).frame(height: 120)
            Text("Chọn khoảng thời gian rồi bấm Quét.")
                .font(.system(size: 13.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var scanningView: some View {
        VStack(spacing: 36) {
            Spacer()
            ScanIconsView(step: store.scanStep, active: true).frame(height: 130)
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
            Text("Cần Soul đang chạy (Docker) và tài khoản chỉ đọc. Vào Cài đặt → «Tạo tài khoản chỉ đọc» / «Kiểm tra từng bước».")
                .font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
            Button("Mở Cài đặt") { dismiss(); store.destination = .settings }.buttonStyle(LiquidGlassButtonStyle(prominent: true))
            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14)
    }

    // MARK: Results

    private func summary(_ scan: UsageScan) -> some View {
        let s = scan.sufficiency(minTurns: store.scanMinTurns, minIssues: store.scanMinIssues)
        return VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 10) {
                LiquidKPICard(label: "Lượt chat", value: "\(scan.turns.count)", subtitle: "\(scan.issues.count) lượt có vấn đề")
                LiquidKPICard(label: "Thành công", value: String(format: "%.1f%%", scan.successRate), subtitle: "\(scan.failedCount) lỗi",
                              valueColor: scan.successRate >= 98 ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral)
                LiquidKPICard(label: "Chậm ≥30s", value: "\(scan.slowCount)", subtitle: "p50 \(scan.p50Ms / 1000)s · p95 \(scan.p95Ms / 1000)s")
                LiquidKPICard(label: "Đề xuất ký ức", value: "\(scan.memoryProposedCount)", subtitle: "\(scan.memoryRejectedCount) bị từ chối")
                LiquidKPICard(label: "Công cụ", value: "\(scan.toolCounts.values.reduce(0, +))", subtitle: "\(scan.toolCounts.count) loại")
                LiquidKPICard(label: "Độ đủ dữ liệu", value: "\(Int(s.fraction * 100))%", subtitle: s.enough ? "đủ để nhận xét" : "chưa đủ",
                              valueColor: s.enough ? LiquidPalette.accentEmerald : LiquidPalette.accentAmber)
            }
            VStack(alignment: .leading, spacing: 5) {
                ProgressView(value: s.fraction).tint(s.enough ? LiquidPalette.accentEmerald : LiquidPalette.accentAmber)
                    .animation(.easeOut(duration: 0.8), value: s.fraction)
                Text("\(s.text) (ngưỡng chỉnh trong Cài đặt)").font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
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
        let s = scan.sufficiency(minTurns: store.scanMinTurns, minIssues: store.scanMinIssues)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("VÒNG NHẬN XÉT CẢI TIẾN")
                    .font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                Spacer()
                if !s.enough {
                    LiquidPill(text: "Chưa đủ dữ liệu: \(s.text)", dotColor: LiquidPalette.accentAmber, tint: LiquidPalette.accentAmber)
                }
            }
            if let review = store.usageReview {
                reviewResult(review, scan: scan)
            } else {
                HStack(alignment: .top, spacing: 10) {
                    ModelPickerRow(provider: $reviewProvider, model: $reviewModel, effort: $reviewEffort, providerWidth: 96, modelWidth: 200, effortWidth: 96)
                    Button(showDigest ? "Ẩn gói gửi đi" : "Xem gói gửi đi") { showDigest.toggle(); digestSeen = true }
                        .buttonStyle(LiquidGlassButtonStyle())
                    Button {
                        store.runUsageReview(scan: scan, digest: scan.digest(), provider: reviewProvider, model: reviewModel,
                                             effort: reviewProvider == .agy ? nil : reviewEffort)
                    } label: {
                        Label(store.usageReviewRunning ? "Đang nhận xét…" : "Chạy vòng nhận xét cải tiến", systemImage: "sparkles")
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                    .disabled(!s.enough || !digestSeen || store.usageReviewRunning || store.isBusy || store.isStopped)
                    .help(!digestSeen ? "Xem gói gửi đi trước khi gửi" : "Gửi gói này tới model đã chọn (chỉ đọc), nhận danh sách đề xuất")
                    Spacer()
                }
                if !digestSeen {
                    Text("Bắt buộc xem gói gửi đi trước: gói gồm thống kê và từng lượt chat (đã che khoá, token, mật khẩu), lượt có vấn đề trước.")
                        .font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentAmber)
                }
                if showDigest {
                    ScrollView {
                        Text(scan.digest())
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
                            Text(p.title).font(.system(size: 13.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                            LiquidPill(text: p.itemKind.label, tint: LiquidPalette.accentBlue)
                            if !p.gate.isEmpty { LiquidPill(text: p.gate, tint: LiquidPalette.accentAmber) }
                            if !p.evidence.isEmpty { LiquidPill(text: "lượt " + p.evidence.map { "\($0)" }.joined(separator: ", "), tint: LiquidPalette.accentEmerald) }
                        }
                        MarkdownText("**Vấn đề:** \(p.problem)").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        MarkdownText("**Hướng sửa:** \(p.fix)").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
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
                        Label("Tạo \(picked.count) mục cho Vòng \(store.currentCycleNumber)", systemImage: "plus.circle.fill")
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                    .disabled(picked.isEmpty)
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
            }
        }()
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("TỪNG LƯỢT (\(turns.count))")
                    .font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                Spacer()
                Picker("", selection: $filter) {
                    ForEach(TurnFilter.allCases) { f in Text(f.rawValue).tag(f) }
                }
                .pickerStyle(.segmented)
                .frame(width: 460)
            }
            if turns.isEmpty {
                Text("Không có lượt nào khớp bộ lọc.").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textMuted(scheme)).padding(8)
            }
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(turns.prefix(300)) { t in turnCard(t) }
            }
        }
    }

    private func turnCard(_ t: UsageTurn) -> some View {
        let open = expanded.contains(t.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Lượt \(t.id)").font(.system(size: 11.5, weight: .semibold, design: .monospaced)).foregroundColor(LiquidPalette.accentBlue)
                Text([t.createdAt.map { AnswerCompareView.dateText($0) }, t.model, "\(t.elapsedMs / 1000)s"].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
                ForEach(t.issueLabels, id: \.self) { l in LiquidPill(text: l, tint: LiquidPalette.accentCoral) }
                if !t.tools.isEmpty { LiquidPill(text: t.tools.joined(separator: ", "), tint: LiquidPalette.accentBlue) }
                Spacer()
                Button(open ? "Thu gọn" : "Xem đủ") { if open { expanded.remove(t.id) } else { expanded.insert(t.id) } }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundColor(LiquidPalette.accentBlue).pointerCursor()
            }
            HStack(alignment: .top, spacing: 6) {
                Text("Sếp:").font(.system(size: 12, weight: .semibold)).foregroundColor(LiquidPalette.textMuted(scheme)).frame(width: 36, alignment: .leading)
                Text(t.input).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary(scheme))
                    .lineLimit(open ? nil : 2).textSelection(.enabled)
            }
            HStack(alignment: .top, spacing: 6) {
                Text("Soul:").font(.system(size: 12, weight: .semibold)).foregroundColor(LiquidPalette.accentBlue).frame(width: 36, alignment: .leading)
                if open {
                    MarkdownDocument(t.output.isEmpty ? "_(không trả lời)_" : t.output, baseSize: 12.5)
                } else {
                    MarkdownText(t.output.isEmpty ? "_(không trả lời)_" : t.output)
                        .font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary(scheme)).lineLimit(3)
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 11)
    }
}

/// The scan as a row of icons that pop up one by one with its steps: the database, the owner's messages, Soul (bot) answering,
/// the tools, the memories, then the chip that sums it up. The current icon pulses; finished ones get a check.
struct ScanIconsView: View {
    let step: Int
    let active: Bool
    @State private var pulse = false

    /// (icon, step it belongs to, is an emoji)
    private let tokens: [(String, Int, Bool)] = [
        ("cylinder.split.1x2.fill", 0, false),
        ("message.fill", 1, false),
        ("🤖", 1, true),
        ("wrench.and.screwdriver.fill", 2, false),
        ("brain", 3, false),
        ("cpu", 4, false),
    ]

    var body: some View {
        HStack(spacing: 18) {
            ForEach(Array(tokens.enumerated()), id: \.offset) { i, t in
                let shown = !active || step >= t.1
                let done = active && step > t.1
                let current = active && step == t.1
                ZStack(alignment: .topTrailing) {
                    ZStack {
                        Circle()
                            .fill(LiquidPalette.accentBlue.opacity(current ? 0.22 : (done ? 0.14 : 0.08)))
                            .frame(width: 66, height: 66)
                        if current {
                            Circle()
                                .stroke(LiquidPalette.accentBlue.opacity(pulse ? 0 : 0.55), lineWidth: 2)
                                .frame(width: 66, height: 66)
                                .scaleEffect(pulse ? 1.45 : 1)
                        }
                        if t.2 {
                            Text(t.0).font(.system(size: 30))
                        } else {
                            Image(systemName: t.0)
                                .font(.system(size: 26, weight: .semibold))
                                .foregroundColor(done ? LiquidPalette.accentEmerald : LiquidPalette.accentBlue)
                        }
                    }
                    if done {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 17))
                            .foregroundColor(LiquidPalette.accentEmerald)
                            .background(Circle().fill(Color.white).frame(width: 14, height: 14))
                            .transition(.scale)
                    }
                }
                .scaleEffect(shown ? (current && pulse ? 1.08 : 1) : 0.3)
                .opacity(shown ? (active ? 1 : 0.45) : 0)
                .offset(y: shown ? 0 : 18)
                // The bot answers a beat after the message appears.
                .animation(.spring(response: 0.45, dampingFraction: 0.6).delay(t.2 ? 0.35 : 0), value: step)
                .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: pulse)
            }
        }
        .onAppear { if active { pulse = true } }
        .onChange(of: active) { pulse = $0 }
    }
}
