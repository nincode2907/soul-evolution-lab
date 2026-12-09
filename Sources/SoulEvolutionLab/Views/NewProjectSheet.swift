import SoulLabKit
import SwiftUI

/// A project is born here: the owner writes the idea, sees the list of what the lab will do for this kind of project,
/// presses «Khởi tạo», and each line ticks as it is done (git, ports, Docker, AI setup by his own skill, GitHub…).
struct NewProjectSheet: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @Environment(\.dismiss) private var dismiss
    /// Filled when the owner skips the discussion in «Phòng ý tưởng».
    var initialName = ""
    var initialIdea = ""

    @State private var name = ""
    @State private var idea = ""
    @State private var kind: ProjectKind = .dockerWeb
    @State private var createGitHub = true
    @State private var aiBootstrap = true
    @State private var provider: WorkerProvider = .claude
    @State private var model = ""
    @State private var effort: WorkerEffort = .medium
    @State private var skillPath = ProjectBirth.defaultSkillPath
    @State private var disabled: Set<BirthStepID> = []

    private var eco: EcosystemStore { store.eco }
    private var started: Bool { eco.birthSteps.contains { $0.status != .pending } }
    private var spec: BirthSpec {
        BirthSpec(name: name.trimmingCharacters(in: .whitespaces), idea: idea.trimmingCharacters(in: .whitespacesAndNewlines), kind: kind,
                  createGitHub: createGitHub, aiBootstrap: aiBootstrap, provider: provider, model: model, effort: effort.rawValue, skillPath: skillPath)
    }
    private var skills: [(name: String, path: String)] {
        let dir = NSHomeDirectory() + "/.claude/skills"
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).sorted()
            .map { (name: $0, path: "\(dir)/\($0)/SKILL.md") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }
    private var exists: Bool { !spec.slug.isEmpty && FileManager.default.fileExists(atPath: spec.repoPath) }

    var body: some View {
        ZStack {
            LiquidCanvasBackground()
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Tạo project mới").font(.system(size: 20, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                        Text(spec.slug.isEmpty ? "Thư mục: \(Portfolio.defaultRoot)/…" : "Thư mục: \(spec.repoPath)")
                            .font(.system(size: 11.5, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme)).lineLimit(1)
                    }
                    Spacer()
                }

                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        TextField("Tên project (vd: Sổ Quán Cà Phê)", text: $name).textFieldStyle(.roundedBorder)
                        Picker("", selection: $kind) {
                            ForEach(ProjectKind.allCases) { k in Label(k.label, systemImage: k.icon).tag(k) }
                        }
                        .labelsHidden().frame(width: 190)
                    }
                    OwnerNoteBox(title: "Ý TƯỞNG CỦA SẾP",
                                 placeholder: "Project này để làm gì, cho ai dùng, điều gì là quan trọng nhất. AI dựng nền dựa vào đoạn này; nó cũng được ghi vào README và docs/idea.md.",
                                 text: $idea, height: 76)
                    HStack(spacing: 14) {
                        Toggle("AI dựng nền theo skill", isOn: $aiBootstrap).font(.system(size: 12.5))
                        Toggle("Tạo repo GitHub riêng tư và push", isOn: $createGitHub).font(.system(size: 12.5))
                        Spacer()
                    }
                    if aiBootstrap {
                        HStack(spacing: 8) {
                            Picker("Skill:", selection: $skillPath) {
                                ForEach(skills, id: \.path) { s in Text(s.name).tag(s.path) }
                            }
                            .frame(width: 280)
                            ModelPickerRow(provider: $provider, model: $model, effort: $effort, providerWidth: 100, modelWidth: nil, effortWidth: 96, remember: "birth.ai")
                        }
                    }
                }
                .padding(13)
                .liquidGlassCard(cornerRadius: 14)
                .disabled(started)

                VStack(alignment: .leading, spacing: 7) {
                    Text("VIỆC LAB SẼ LÀM (THEO LOẠI PROJECT)").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                    ForEach(eco.birthSteps) { step in
                        HStack(alignment: .top, spacing: 9) {
                            stepMark(step)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(step.title).font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(isOn(step) ? LiquidPalette.textPrimary(scheme) : LiquidPalette.textMuted(scheme))
                                    .strikethrough(!isOn(step))
                                Text(step.message.isEmpty ? step.detail : step.message)
                                    .font(.system(size: 11.5))
                                    .foregroundColor(step.status == .failed ? LiquidPalette.accentCoral : LiquidPalette.textSecondary(scheme))
                                    .lineLimit(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { toggle(step) }
                    }
                    if eco.birthSteps.isEmpty {
                        Text("Nhập tên project để xem danh sách việc.").font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme))
                    }
                }
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .liquidGlassCard(cornerRadius: 14)

                if exists && !started {
                    Text("Thư mục \(spec.slug) đã có: lab giữ nguyên file đang có và chỉ làm các bước còn thiếu.")
                        .font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentAmber)
                }

                HStack {
                    if !started {
                        Text("Bấm vào một dòng để bỏ hoặc bật bước đó.").font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                    }
                    Spacer()
                    Button(eco.birthFinished ? "Đóng" : "Huỷ") { close() }.buttonStyle(LiquidGlassButtonStyle()).disabled(eco.birthRunning)
                    if eco.birthFinished {
                        Button("Mở project") {
                            let id = spec.slug
                            close()
                            store.selectProject(id)
                            store.destination = .overview
                        }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                    } else {
                        Button {
                            eco.runBirth(enabled: Set(eco.birthSteps.map(\.id)).subtracting(disabled))
                        } label: {
                            if eco.birthRunning { ProgressView().controlSize(.small) }
                            else { Label(eco.birthSteps.contains { $0.status == .failed } ? "Chạy tiếp" : "Khởi tạo", systemImage: "sparkles") }
                        }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                        .disabled(eco.birthRunning || spec.slug.isEmpty || spec.idea.isEmpty || store.isBusy && !eco.birthRunning || (aiBootstrap && model.isEmpty))
                    }
                }
            }
            .padding(22)
        }
        .frame(width: 720)
        .onAppear {
            if name.isEmpty { name = initialName }
            if idea.isEmpty { idea = initialIdea }
            provider = store.defaultWorkerProvider
            model = store.defaultWorkerModel
            effort = store.defaultWorkerEffort
            if eco.registry == nil { store.refreshEcosystem() }
            if !eco.birthRunning { eco.clearBirth() }
            replan()
        }
        .onChange(of: name) { _ in replan() }
        .onChange(of: kind) { _ in replan() }
        .onChange(of: createGitHub) { _ in replan() }
        .onChange(of: aiBootstrap) { _ in replan() }
        .onChange(of: model) { _ in replan() }
        .onChange(of: skillPath) { _ in replan() }
        .onChange(of: idea) { _ in if !started { eco.birthSpec = spec } }
        .interactiveDismissDisabled(eco.birthRunning)
    }

    /// The list follows what the owner picks, until the first step has run.
    private func replan() {
        guard !started, !eco.birthRunning else { return }
        if spec.slug.isEmpty { eco.clearBirth() } else { eco.planBirth(spec) }
        disabled = Set(eco.birthSteps.filter { !$0.enabled }.map(\.id))
    }

    private func isOn(_ step: BirthStep) -> Bool { step.status == .done || !disabled.contains(step.id) }

    /// Only the optional steps can be switched off; the others are what makes the folder a project.
    private func toggle(_ step: BirthStep) {
        guard !eco.birthRunning, step.status != .done, [.ports, .docker, .manifest, .ai, .github].contains(step.id) else { return }
        if disabled.contains(step.id) { disabled.remove(step.id) } else { disabled.insert(step.id) }
        if step.id == .ai { aiBootstrap = !disabled.contains(.ai) }
        if step.id == .github { createGitHub = !disabled.contains(.github) }
    }

    private func close() {
        eco.clearBirth()
        dismiss()
    }

    private func stepMark(_ step: BirthStep) -> some View {
        Group {
            if !isOn(step) || step.status == .skipped {
                Image(systemName: "minus.circle").foregroundColor(LiquidPalette.textMuted(scheme))
            } else {
                switch step.status {
                case .pending: Image(systemName: "circle").foregroundColor(LiquidPalette.textMuted(scheme))
                case .running: ProgressView().controlSize(.small)
                case .done: Image(systemName: "checkmark.circle.fill").foregroundColor(LiquidPalette.accentEmerald)
                case .failed: Image(systemName: "xmark.circle.fill").foregroundColor(LiquidPalette.accentCoral)
                case .skipped: Image(systemName: "minus.circle").foregroundColor(LiquidPalette.textMuted(scheme))
                }
            }
        }
        .font(.system(size: 15)).frame(width: 20, height: 20)
    }
}
