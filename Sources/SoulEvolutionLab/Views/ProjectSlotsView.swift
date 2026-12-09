import SoulLabKit
import SwiftUI

/// The selected project's own panels and what they last showed. Commands run off the main thread.
@MainActor
final class SlotsModel: ObservableObject {
    static let shared = SlotsModel()
    @Published private(set) var slots: [String: [ProjectSlot]] = [:]
    @Published private(set) var values: [String: SlotValue] = [:]
    @Published private(set) var loading: Set<String> = []
    weak var db: LabDatabase?

    func reload(projectId: String) {
        guard let db else { return }
        slots[projectId] = ProjectSlots.load(db: db, projectId: projectId)
        objectWillChange.send()
    }

    func list(_ projectId: String, place: ProjectSlot.Place) -> [ProjectSlot] {
        (slots[projectId] ?? []).filter { $0.place == place }
    }

    func key(_ projectId: String, _ slot: ProjectSlot) -> String { projectId + "/" + slot.id }

    func evaluate(project: Project, place: ProjectSlot.Place, force: Bool = false) {
        if slots[project.id] == nil { reload(projectId: project.id) }
        for slot in list(project.id, place: place) where slot.kind != .button {
            let k = key(project.id, slot)
            if loading.contains(k) { continue }
            if !force, let v = values[k], Date().timeIntervalSince(v.at) < 60 { continue }
            run(slot, project: project)
        }
    }

    func run(_ slot: ProjectSlot, project: Project) {
        let k = key(project.id, slot)
        loading.insert(k)
        let repo = project.repoPath
        Task.detached {
            let v = ProjectSlots.evaluate(slot, repoPath: repo)
            await MainActor.run {
                SlotsModel.shared.values[k] = v
                SlotsModel.shared.loading.remove(k)
            }
        }
    }

    func save(_ list: [ProjectSlot], projectId: String) throws {
        guard let db else { return }
        try ProjectSlots.save(list, db: db, projectId: projectId)
        reload(projectId: projectId)
    }
}

/// «Ô riêng của project» on a screen: data-defined panels, a manual editor, and «Nhờ AI» (config lane, no build).
struct ProjectSlotsSection: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @ObservedObject private var model = SlotsModel.shared
    let place: ProjectSlot.Place
    @State private var editing = false
    @State private var confirmButton: ProjectSlot?

    var body: some View {
        if let project = store.selectedProject {
            let list = model.list(project.id, place: place)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("Ô RIÊNG CỦA \(project.name.uppercased())")
                        .font(.system(size: 10.5, weight: .semibold)).tracking(1.0).foregroundColor(LiquidPalette.textMuted(scheme))
                    Spacer()
                    if !list.isEmpty {
                        Button { model.evaluate(project: project, place: place, force: true) } label: { Image(systemName: "arrow.clockwise") }
                            .buttonStyle(.plain).foregroundColor(LiquidPalette.textSecondary(scheme)).pointerCursor().help("Chạy lại các ô")
                    }
                    Button { editing = true } label: { Label("Sửa ô", systemImage: "slider.horizontal.3") }
                        .buttonStyle(LiquidGlassButtonStyle())
                    Button {
                        TweakCenter.shared.pick(EditAnchor(id: "slot.\(place.rawValue)", title: "Ô riêng của project (\(place.label))",
                                                           file: "SoulEvolutionLab/Views/ProjectSlotsView.swift", line: 1))
                    } label: { Label("Nhờ AI thêm ô", systemImage: "sparkles") }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                        .help("Gõ điều muốn thấy (ví dụ: số container đang chạy, 20 dòng log cuối): AI đọc repo và viết ô, không build lại app.")
                }
                if list.isEmpty {
                    Text("Chưa có ô nào. Ô riêng hiện kết quả lệnh, con số, file hoặc nút chạy lệnh của riêng project này.")
                        .font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme))
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 10)], alignment: .leading, spacing: 10) {
                        ForEach(list) { slot in card(slot, project: project) }
                    }
                }
            }
            .padding(14)
            .liquidGlassCard(cornerRadius: 14)
            .editable("slot.\(place.rawValue)", "Ô riêng của project (\(place.label))")
            .onAppear {
                model.db = store.db
                model.evaluate(project: project, place: place)
            }
            .onChange(of: store.selectedProjectId) { _ in
                if let p = store.selectedProject { model.evaluate(project: p, place: place) }
            }
            .sheet(isPresented: $editing) {
                SlotEditorSheet(project: project, place: place, slots: ProjectSlots.load(db: store.db, projectId: project.id))
                    .environmentObject(store)
                    .preferredColorScheme(store.preferredScheme)
            }
            .alert("Chạy lệnh này trong \(project.name)?", isPresented: Binding(get: { confirmButton != nil }, set: { if !$0 { confirmButton = nil } }),
                   presenting: confirmButton) { slot in
                Button("Chạy") { model.run(slot, project: project) }
                Button("Thôi", role: .cancel) {}
            } message: { slot in
                Text(slot.value)
            }
        }
    }

    private func card(_ slot: ProjectSlot, project: Project) -> some View {
        let k = model.key(project.id, slot)
        let value = model.values[k]
        let busy = model.loading.contains(k)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: slot.kind.icon).foregroundColor(LiquidPalette.accentBlue)
                Text(slot.title).font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme)).lineLimit(1)
                Spacer()
                if busy { ProgressView().scaleEffect(0.45).frame(width: 14, height: 14) }
            }
            switch slot.kind {
            case .metric:
                Text(value?.text ?? "…").font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundColor(value?.ok == false ? LiquidPalette.accentCoral : LiquidPalette.textPrimary(scheme))
                    .shimmerIf(busy && value == nil)
            case .command, .file:
                ScrollView {
                    Text(value?.text ?? (busy ? "Đang chạy…" : ""))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(value?.ok == false ? LiquidPalette.accentCoral : LiquidPalette.textSecondary(scheme))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(height: 96)
            case .link:
                if let url = URL(string: slot.value) {
                    Link(slot.value, destination: url).font(.system(size: 12)).lineLimit(1).pointerCursor()
                }
            case .button:
                Button { confirmButton = slot } label: { Label("Chạy", systemImage: "play.fill") }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                if let value { Text(String(value.text.suffix(300))).font(.system(size: 10.5, design: .monospaced)).foregroundColor(LiquidPalette.textSecondary(scheme)).lineLimit(4) }
            }
            if !slot.note.isEmpty {
                Text(slot.note).font(.system(size: 10.5)).foregroundColor(LiquidPalette.textMuted(scheme)).lineLimit(2)
            }
        }
        .padding(10)
        .liquidGlassCard(cornerRadius: 10)
        .help(slot.kind == .link ? slot.value : "\(slot.kind.label): \(slot.value)")
    }
}

private extension View {
    @ViewBuilder func shimmerIf(_ on: Bool) -> some View {
        if on { self.shimmer() } else { self }
    }
}

/// Add, change and remove a project's panels by hand.
struct SlotEditorSheet: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    let project: Project
    let place: ProjectSlot.Place
    @State var slots: [ProjectSlot]
    @State private var problems: [String] = []

    var body: some View { sheetBody.tweakablePopup("slot-editor", "Cả hộp sửa ô riêng") }


    @ViewBuilder private var sheetBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ô riêng của \(project.name)").font(.system(size: 16, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme))
            ScrollView {
                VStack(spacing: 10) {
                    ForEach($slots) { $slot in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                TextField("Tên ô", text: $slot.title).textFieldStyle(.roundedBorder)
                                Picker("", selection: $slot.kind) { ForEach(ProjectSlot.Kind.allCases, id: \.self) { Text($0.label).tag($0) } }
                                    .labelsHidden().frame(width: 140)
                                Picker("", selection: $slot.place) { ForEach(ProjectSlot.Place.allCases, id: \.self) { Text($0.label).tag($0) } }
                                    .labelsHidden().frame(width: 110)
                                Button { slots.removeAll { $0.id == slot.id } } label: { Image(systemName: "trash") }
                                    .buttonStyle(.plain).foregroundColor(LiquidPalette.accentCoral).pointerCursor()
                            }
                            TextField(placeholder(slot.kind), text: $slot.value).textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                            if slot.kind == .metric {
                                HStack {
                                    TextField("Regex lấy số (nhóm 1), để trống = số đầu tiên", text: $slot.pattern).textFieldStyle(.roundedBorder)
                                    TextField("Đơn vị", text: $slot.unit).textFieldStyle(.roundedBorder).frame(width: 90)
                                }
                            }
                            TextField("Ghi chú (không bắt buộc)", text: $slot.note).textFieldStyle(.roundedBorder)
                        }
                        .padding(10)
                        .liquidGlassCard(cornerRadius: 10)
                    }
                }
            }
            if !problems.isEmpty {
                Text(problems.joined(separator: "\n")).font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentCoral)
            }
            HStack {
                Button { slots.append(ProjectSlot(id: "o-\(slots.count + 1)", place: place, kind: .command, title: "", value: "")) } label: {
                    Label("Thêm ô", systemImage: "plus")
                }
                .buttonStyle(LiquidGlassButtonStyle())
                Spacer()
                Button("Huỷ") { dismiss() }.buttonStyle(LiquidGlassButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Lưu") {
                    problems = ProjectSlots.problems(slots)
                    guard problems.isEmpty else { return }
                    do {
                        try SlotsModel.shared.save(slots, projectId: project.id)
                        SlotsModel.shared.evaluate(project: project, place: place, force: true)
                        dismiss()
                    } catch { problems = [error.localizedDescription] }
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true))
            }
        }
        .padding(20)
        .frame(width: 680, height: 560)
    }

    private func placeholder(_ kind: ProjectSlot.Kind) -> String {
        switch kind {
        case .command: return "Lệnh chỉ đọc, ví dụ: docker compose ps"
        case .metric: return "Lệnh in ra số, ví dụ: git rev-list --count HEAD"
        case .file: return "Đường dẫn trong repo, ví dụ: logs/app.log"
        case .link: return "https://…"
        case .button: return "Lệnh chạy khi bấm, ví dụ: npm run seed"
        }
    }
}
