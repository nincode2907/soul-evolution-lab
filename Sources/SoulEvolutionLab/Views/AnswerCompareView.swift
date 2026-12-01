import SoulLabKit
import SwiftUI

/// Tab «So sánh» of Hành trình Soul: the same message of the owner, and what Soul answered it in each version
/// (each run on the real model, labelled with the level of that day and, for the lab's own runs, «Trước sửa» / «Sau sửa»).
struct AnswerCompareView: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @State private var query = ""
    @State private var selectedTaskId: String?
    @State private var onePerLevel = true

    private var filtered: [AnswerTask] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.answerTasks }
        return store.answerTasks.filter { t in
            t.id.lowercased().contains(q) || t.ability.lowercased().contains(q)
                || t.inputs.contains { $0.lowercased().contains(q) }
        }
    }

    private var selected: AnswerTask? {
        filtered.first { $0.id == selectedTaskId } ?? filtered.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                LiquidSearchField(placeholder: "Tìm câu sếp nhắn (vd: «đang làm gì»), mã ca hoặc khả năng…", text: $query)
                Toggle("Mỗi mốc cấp một bản", isOn: $onePerLevel)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.system(size: 12))
                    .help("Bật: mỗi mốc «Cấp N · P%» giữ câu trả lời mới nhất, cộng các cặp Trước/Sau sửa của lab. Tắt: mọi lần đo, mới nhất trước.")
                Button {
                    store.loadAnswerHistory(force: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(LiquidGlassButtonStyle())
                .disabled(store.answerHistoryLoading)
                .help("Đọc lại các result.json")
            }

            if store.answerHistoryLoading && store.answerTasks.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.7)
                    Text("Đang đọc các lần đo trên model thật…")
                        .font(.system(size: 13))
                        .foregroundColor(LiquidPalette.textMuted(scheme))
                }
                .padding()
                Spacer()
            } else if store.answerTasks.isEmpty {
                Text("Chưa có lần đo nào có câu trả lời. Lab đọc `storage/app/private/eval/**/result.json` của dự án và bản sao lab giữ ở `~/.soul-lab/artifacts/results/`.")
                    .font(.system(size: 13))
                    .foregroundColor(LiquidPalette.textMuted(scheme))
                    .padding()
                Spacer()
            } else {
                HStack(alignment: .top, spacing: 14) {
                    taskList.frame(width: 330)
                    if let task = selected {
                        taskDetail(task)
                    }
                }
            }
        }
        .onAppear { store.loadAnswerHistory() }
    }

    private var taskList: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 8) {
                Text("\(filtered.count) ca có câu trả lời")
                    .font(.system(size: 10.5, weight: .semibold)).tracking(0.6)
                    .foregroundColor(LiquidPalette.textMuted(scheme))
                ForEach(filtered) { task in
                    let active = task.id == selected?.id
                    Button {
                        selectedTaskId = task.id
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(task.latestPass == true ? LiquidPalette.accentEmerald : (task.latestPass == false ? LiquidPalette.accentCoral : LiquidPalette.textMuted(scheme)))
                                    .frame(width: 6, height: 6)
                                Text(task.id)
                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                    .foregroundColor(LiquidPalette.accentBlue)
                                Spacer()
                                Text("\(task.samples.count) bản")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(LiquidPalette.textMuted(scheme))
                            }
                            Text(task.inputs.last ?? task.ability)
                                .font(.system(size: 12.5))
                                .foregroundColor(LiquidPalette.textPrimary(scheme))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(active ? LiquidPalette.accentBlue.opacity(0.14) : Color.clear)
                        )
                        .liquidGlassCard(cornerRadius: 10)
                    }
                    .buttonStyle(.plain)
                    .pointerCursor()
                }
            }
        }
    }

    private func taskDetail(_ task: AnswerTask) -> some View {
        let samples = onePerLevel ? AnswerHistory.latestPerLevel(task.samples) : task.samples
        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(task.id)
                        .font(.system(size: 16, weight: .bold, design: .monospaced))
                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                    if !task.ability.isEmpty {
                        Text(task.ability)
                            .font(.system(size: 12.5))
                            .foregroundColor(LiquidPalette.textSecondary(scheme))
                    }
                    Text("Bộ đo: \(task.suites.joined(separator: ", ")) · \(samples.count)/\(task.samples.count) bản đang hiện")
                        .font(.system(size: 11))
                        .foregroundColor(LiquidPalette.textMuted(scheme))
                }

                ForEach(samples) { sample in
                    sampleCard(sample)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func sampleCard(_ s: AnswerSample) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                LiquidPill(
                    text: s.levelLabel ?? "Trước thang 7 cấp",
                    dotColor: LiquidPalette.accentBlue,
                    tint: LiquidPalette.accentBlue,
                    filled: true
                )
                if let tag = s.labTag {
                    LiquidPill(text: tag, dotColor: LiquidPalette.accentAmber, tint: LiquidPalette.accentAmber)
                }
                Text([s.startedAt.map(Self.dateText), s.model, s.suite, s.repeatIndex > 1 ? "lượt \(s.repeatIndex)" : nil]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 11))
                    .foregroundColor(LiquidPalette.textMuted(scheme))
                Spacer()
                if let pass = s.pass {
                    LiquidPill(
                        text: pass ? "Đạt" : "Trượt",
                        dotColor: pass ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral,
                        tint: pass ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral
                    )
                }
            }
            ForEach(Array(s.turns.enumerated()), id: \.offset) { _, turn in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top, spacing: 6) {
                        Text("Sếp:")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(LiquidPalette.textMuted(scheme))
                            .frame(width: 36, alignment: .leading)
                        Text(turn.input)
                            .font(.system(size: 12.5))
                            .foregroundColor(LiquidPalette.textSecondary(scheme))
                            .textSelection(.enabled)
                    }
                    HStack(alignment: .top, spacing: 6) {
                        Text("Soul:")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(LiquidPalette.accentBlue)
                            .frame(width: 36, alignment: .leading)
                        MarkdownText(turn.answer.isEmpty ? "_(không trả lời)_" : turn.answer)
                            .font(.system(size: 13))
                            .foregroundColor(LiquidPalette.textPrimary(scheme))
                            .textSelection(.enabled)
                    }
                }
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 12)
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd/MM HH:mm"
        return f
    }()

    static func dateText(_ d: Date) -> String { formatter.string(from: d) }
}
