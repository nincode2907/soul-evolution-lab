import SoulLabKit
import SwiftUI

/// «Biến môi trường» of a project: each variable of `.env.example` with its explanation and suggested value, and whether `.env`
/// has it (set, empty, missing). Values of `.env` are never shown: the owner opens it in his own editor and edits it there.
struct EnvFilePanel: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    let project: Project
    @State private var report: EnvFileReport?
    @State private var loaded = false
    @State private var open = false
    @State private var error = ""

    var body: some View {
        Group {
            if let report {
                card(report)
            } else if loaded {
                EmptyView()
            } else {
                Color.clear.frame(height: 1)
            }
        }
        .task(id: project.id) { reload() }
    }

    private func reload() {
        let repo = project.repoPath
        let rules = EnvRuleStore(paths: store.paths).load()
        report = EnvFile.report(repo: repo, rules: rules, tracked: EnvFile.envNotIgnored)
        loaded = true
        if let r = report, !r.problems.isEmpty || (!r.envExists && r.exampleExists) { open = true }
    }

    private func card(_ r: EnvFileReport) -> some View {
        let problems = r.problems
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { open.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                            .rotationEffect(.degrees(open ? 90 : 0)).foregroundColor(LiquidPalette.textMuted(scheme))
                        Text("Biến môi trường").font(.system(size: 13, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                        summary(r, problems: problems)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).pointerCursor()
                Spacer()
                if r.envExists {
                    Button("Mở .env") { openInEditor(r.envPath) }.buttonStyle(LiquidGlassButtonStyle(prominent: !problems.isEmpty))
                        .help("Mở bằng trình soạn thảo mặc định. App không đọc ra giá trị trong .env.")
                } else if r.exampleExists {
                    Button("Tạo .env từ .env.example") { create(r) }.buttonStyle(LiquidGlassButtonStyle(prominent: true))
                        .help("Chép .env.example thành .env rồi mở để sửa.")
                }
                if r.exampleExists {
                    Button("Mở .env.example") { openInEditor(r.examplePath) }.buttonStyle(LiquidGlassButtonStyle())
                }
                Button { reload() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(LiquidGlassButtonStyle()).help("Đọc lại sau khi sửa")
            }
            if open { details(r) }
            if !error.isEmpty {
                Text(error).font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentCoral)
            }
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 12)
    }

    @ViewBuilder private func summary(_ r: EnvFileReport, problems: [EnvFileReport.Variable]) -> some View {
        if !r.envExists {
            LiquidPill(text: "chưa có .env", dotColor: LiquidPalette.accentCoral)
        } else if !problems.isEmpty {
            LiquidPill(text: "\(problems.count) biến cần sửa", dotColor: LiquidPalette.accentAmber)
        } else {
            let unset = r.variables.filter { $0.status == .missing }.count
            LiquidPill(text: "\(r.variables.count) biến" + (unset > 0 ? " · \(unset) dùng mặc định" : " · đủ"), dotColor: LiquidPalette.accentEmerald)
        }
        if r.envTracked { LiquidPill(text: ".env chưa được gitignore", dotColor: LiquidPalette.accentCoral) }
    }

    private func details(_ r: EnvFileReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Giải thích và giá trị gợi ý lấy từ .env.example. App chỉ báo biến trong .env có giá trị, trống hay thiếu, không hiện giá trị. Sửa trong trình soạn thảo rồi bấm ↻; project chạy Docker cần dựng lại container để nhận giá trị mới.")
                .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
            if !r.exampleExists {
                Text("Project chưa có .env.example nên không có giải thích. Nhờ AI thêm .env.example (kèm chú thích từng biến) bằng một ticket.")
                    .font(.system(size: 12)).foregroundColor(LiquidPalette.accentAmber)
            }
            ForEach(r.variables) { v in row(v) }
            if !r.extraKeys.isEmpty {
                Text("Chỉ có trong .env (không có trong .env.example): \(r.extraKeys.joined(separator: ", "))")
                    .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
            }
            if r.envTracked {
                Text(".gitignore của repo không bỏ qua .env: khoá trong đó có thể bị commit. Thêm `.env` vào .gitignore.")
                    .font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentCoral)
            }
        }
    }

    private func row(_ v: EnvFileReport.Variable) -> some View {
        let (icon, color, label): (String, Color, String) = {
            switch v.status {
            case .set: return ("checkmark.circle.fill", LiquidPalette.accentEmerald, v.sameAsSuggested ? "có giá trị · đúng như gợi ý" : "có giá trị")
            case .empty:
                let bad = !v.suggested.isEmpty || v.namedByRule
                return (bad ? "exclamationmark.circle.fill" : "circle", bad ? LiquidPalette.accentAmber : LiquidPalette.textMuted(scheme), "trống")
            case .missing where v.namedByRule: return ("exclamationmark.circle.fill", LiquidPalette.accentAmber, "chưa đặt trong .env")
            case .missing: return ("circle.dashed", LiquidPalette.textMuted(scheme), "chưa đặt · app dùng mặc định")
            }
        }()
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).foregroundColor(color).font(.system(size: 13)).padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(v.key).font(.system(size: 12.5, weight: .semibold, design: .monospaced)).foregroundColor(LiquidPalette.textPrimary(scheme))
                        .textSelection(.enabled)
                    Text(label).font(.system(size: 11)).foregroundColor(color)
                    if v.namedByRule {
                        LiquidPill(text: "có trong luật môi trường", dotColor: LiquidPalette.accentBlue)
                            .help("Một luật môi trường của lab nói cách đặt biến này: xem tab «Luật môi trường · AI» trong «Sửa My Lab».")
                    }
                }
                if !v.note.isEmpty {
                    Text(v.note).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme)).textSelection(.enabled)
                }
                if !v.suggested.isEmpty {
                    Text("Gợi ý: \(v.suggested)").font(.system(size: 11.5, design: .monospaced))
                        .foregroundColor(LiquidPalette.textMuted(scheme)).textSelection(.enabled)
                }
            }
        }
    }

    private func openInEditor(_ path: String) {
        let out = try? ProcessRunner.run(executable: "/usr/bin/open", arguments: ["-t", path], timeoutSeconds: 10)
        error = out?.exitCode == 0 ? "" : "Không mở được \(path) bằng trình soạn thảo."
    }

    private func create(_ r: EnvFileReport) {
        do {
            try EnvFile.createFromExample(repo: project.repoPath)
            reload()
            openInEditor(r.envPath)
        } catch {
            self.error = "Không tạo được .env: \(error.localizedDescription)"
        }
    }
}
