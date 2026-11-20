import AppKit
import SoulLabKit
import SwiftUI

struct EvidenceView: View {
    @EnvironmentObject var store: LabStore
    @State private var selectedTab = 0
    @State private var selectedTurnIds: Set<Int64> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    LiquidPill(text: "MySQL chỉ đọc · soullab_ro", dotColor: store.dbBundle?.connected == true ? LiquidPalette.accentEmerald : LiquidPalette.accentAmber)
                    Text("Bằng chứng")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundColor(LiquidPalette.textPrimary)
                    Text("Không đọc bảng `memories` và không đọc cột `conversation_turns.context` (L7).")
                        .font(.system(size: 13))
                        .foregroundColor(LiquidPalette.textSecondary)
                }
                Spacer()
                if !selectedTurnIds.isEmpty {
                    Button {
                        createItemFromSelectedTurns()
                    } label: {
                        Label("Tạo mục cải tiến (\(selectedTurnIds.count) lượt)", systemImage: "plus.square.on.square")
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                }
            }

            if let bundle = store.dbBundle {
                if !bundle.connected {
                    setupGuideCard(bundle)
                } else {
                    HStack(spacing: 10) {
                        tabButton(0, title: "Lượt chat lỗi (\(bundle.failedTurns.count))", dot: LiquidPalette.accentCoral)
                        tabButton(1, title: "Từ chối ký ức (\(bundle.rejectedMemories.count))", dot: LiquidPalette.accentAmber)
                        tabButton(2, title: "Tự chẩn đoán gần nhất", dot: LiquidPalette.accentBlue)
                        Spacer()
                    }
                    .padding(8)
                    .liquidGlassCard(cornerRadius: 13)

                    if selectedTab == 0 {
                        failedTurnsList(bundle.failedTurns)
                    } else if selectedTab == 1 {
                        rejectedMemoriesList(bundle.rejectedMemories)
                    } else {
                        diagnosisView(bundle.latestDiagnosis)
                    }
                }
            } else {
                ProgressView("Đang kiểm tra kết nối MySQL chỉ đọc...")
            }
            Spacer(minLength: 0)
        }
        .padding(24)
    }

    private func tabButton(_ index: Int, title: String, dot: Color) -> some View {
        Button {
            selectedTab = index
        } label: {
            LiquidPill(text: title, dotColor: dot, tint: selectedTab == index ? LiquidPalette.accentBlue : .white, filled: selectedTab == index)
        }
        .buttonStyle(.plain)
    }

    private func setupGuideCard(_ bundle: SoulDBBundle) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: "cylinder.split.1x2").font(.title2).foregroundColor(LiquidPalette.accentAmber)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(bundle.configured ? "Chưa kết nối được MySQL chỉ đọc" : "Chưa cấu hình tài khoản chỉ đọc `soullab_ro`")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(LiquidPalette.textPrimary)
                        if let msg = bundle.errorMessage {
                            Text(msg).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary)
                        }
                    }
                }

                Divider().overlay(Color.white.opacity(0.08))

                Text("Bước 1 — Chạy file `sql/readonly-user.sql` một lần trên MySQL của SoulCore:")
                    .font(.system(size: 13, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary)
                Button("Sao chép mẫu SQL tạo `soullab_ro`") {
                    let sql = """
                    CREATE USER IF NOT EXISTS 'soullab_ro'@'%' IDENTIFIED BY '<MAT_KHAU_NG_NHIEN>' WITH MAX_USER_CONNECTIONS 3;
                    GRANT SELECT (id, conversation_id, request_id, input, output, status, provider, model, error, elapsed_ms, created_at, finished_at, path, timings, model_started_at) ON soulcore.conversation_turns TO 'soullab_ro'@'%';
                    GRANT SELECT ON soulcore.model_usage TO 'soullab_ro'@'%';
                    GRANT SELECT ON soulcore.tool_calls TO 'soullab_ro'@'%';
                    GRANT SELECT ON soulcore.research_calls TO 'soullab_ro'@'%';
                    GRANT SELECT ON soulcore.memory_candidates TO 'soullab_ro'@'%';
                    GRANT SELECT ON soulcore.evolution_entries TO 'soullab_ro'@'%';
                    FLUSH PRIVILEGES;
                    """
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(sql, forType: .string)
                    store.bannerSuccess = "Đã sao chép SQL tạo tài khoản `soullab_ro`."
                }
                .buttonStyle(LiquidGlassButtonStyle())

                Text("Bước 2 — Tạo file `\(store.paths.mysqlConfigURL.path)` với quyền `chmod 600`:")
                    .font(.system(size: 13, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary)
                Text("""
                [client]
                host=127.0.0.1
                port=13306
                user=soullab_ro
                password=<MAT_KHAU_DA_TAO>
                database=soulcore
                """)
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(LiquidPalette.textPrimary)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .liquidGlassCard(cornerRadius: 10)
                .textSelection(.enabled)

                Button("Kiểm tra lại kết nối") { store.refreshAll() }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true))
            }
            .padding(18)
            .liquidGlassCard(cornerRadius: 16)
        }
    }

    private func failedTurnsList(_ turns: [FailedTurnEvidence]) -> some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(spacing: 10) {
                if turns.isEmpty {
                    Text("Không có lượt lỗi nào gần đây.").foregroundColor(LiquidPalette.textMuted).padding()
                }
                ForEach(turns) { t in
                    let isSelected = selectedTurnIds.contains(t.id)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Toggle(isOn: Binding(
                                get: { isSelected },
                                set: { on in if on { selectedTurnIds.insert(t.id) } else { selectedTurnIds.remove(t.id) } }
                            )) {
                                Text("TURN-\(t.id) · \(t.createdAt) · \(t.status) (\(t.model), \(t.elapsedMs) ms)")
                                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                                    .foregroundColor(LiquidPalette.accentBlue)
                            }
                            Spacer()
                            if !t.error.isEmpty {
                                LiquidPill(text: String(t.error.prefix(40)), dotColor: LiquidPalette.accentCoral, tint: LiquidPalette.accentCoral)
                            }
                        }
                        Text("Sếp: \(t.input)").font(.system(size: 13)).foregroundColor(LiquidPalette.textPrimary).textSelection(.enabled)
                        if !t.output.isEmpty {
                            Text("Soul: \(t.output)").font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary).textSelection(.enabled)
                        }
                    }
                    .padding(14)
                    .liquidGlassCard(cornerRadius: 14, highlighted: isSelected)
                }
            }
        }
    }

    private func rejectedMemoriesList(_ rows: [MemoryCandidateRow]) -> some View {
        let oanCount = store.memoryReviews.values.filter { $0.verdict == "oan" }.count
        let dungCount = store.memoryReviews.values.filter { $0.verdict == "dung" }.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                LiquidPill(text: "Đã phân loại \(store.memoryReviews.count)/\(rows.count)")
                LiquidPill(text: "Từ chối đúng: \(dungCount)", dotColor: LiquidPalette.accentEmerald, tint: LiquidPalette.accentEmerald)
                LiquidPill(text: "Từ chối oan: \(oanCount)", dotColor: LiquidPalette.accentCoral, tint: LiquidPalette.accentCoral)
                Spacer()
            }
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 8) {
                    ForEach(rows) { row in
                        let current = store.memoryReviews[row.id]?.verdict
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("MEM-\(row.id) · \(row.topic.isEmpty ? "(không chủ đề)" : row.topic)")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundColor(LiquidPalette.textPrimary)
                                Text("Lý do: \(row.rejectionReason.isEmpty ? "—" : row.rejectionReason)")
                                    .font(.system(size: 12))
                                    .foregroundColor(LiquidPalette.textSecondary)
                                Text(row.createdAt).font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted)
                            }
                            Spacer()
                            HStack(spacing: 8) {
                                Button("Đúng") { store.setMemoryReview(candidateId: row.id, verdict: "dung") }
                                    .buttonStyle(LiquidGlassButtonStyle(prominent: current == "dung", tint: LiquidPalette.accentEmerald))
                                Button("Oan") { store.setMemoryReview(candidateId: row.id, verdict: "oan") }
                                    .buttonStyle(LiquidGlassButtonStyle(prominent: current == "oan", tint: LiquidPalette.accentCoral))
                            }
                        }
                        .padding(14)
                        .liquidGlassCard(cornerRadius: 14)
                    }
                }
            }
        }
    }

    private func diagnosisView(_ diag: DiagnosisSnapshot?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let d = diag {
                HStack {
                    LiquidPill(text: "DIAG-\(d.id) · \(d.round)", dotColor: LiquidPalette.accentBlue, tint: LiquidPalette.accentBlue, filled: true)
                    Spacer()
                    Text(d.createdAt).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted)
                }
                Text(d.summary).font(.system(size: 13)).foregroundColor(LiquidPalette.textPrimary).textSelection(.enabled)
                Button("Tạo mục cải tiến từ chẩn đoán này") {
                    _ = store.createItem(
                        title: "Xử lý chẩn đoán #\(d.id) (\(d.round))",
                        summary: d.summary,
                        kind: .fix,
                        evidence: [(ref: "evolution_entry:\(d.id)", type: "diagnosis", text: d.summary)]
                    )
                    store.destination = .items
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true))
            } else {
                Text("Chưa có mục tự chẩn đoán nào trong `evolution_entries`.").foregroundColor(LiquidPalette.textMuted)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 15)
    }

    private func createItemFromSelectedTurns() {
        guard let turns = store.dbBundle?.failedTurns else { return }
        let picked = turns.filter { selectedTurnIds.contains($0.id) }
        guard !picked.isEmpty else { return }
        let refs = picked.map {
            (ref: "turn:\($0.id)", type: "failed_turn", text: "[\($0.status) / \($0.error)] Sếp: \($0.input) | Soul: \($0.output)")
        }
        let first = picked[0]
        _ = store.createItem(
            title: "Sửa lỗi lượt #\(first.id) (\(first.error.isEmpty ? first.status : first.error))",
            summary: "Tạo từ \(picked.count) lượt chat lỗi trong DB chỉ đọc.",
            kind: .fix,
            evidence: refs
        )
        selectedTurnIds.removeAll()
        store.destination = .items
    }
}
