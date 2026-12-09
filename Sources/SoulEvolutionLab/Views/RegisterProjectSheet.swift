import AppKit
import SoulLabKit
import SwiftUI

struct RegisterProjectSheet: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @Environment(\.dismiss) var dismiss

    @State private var name = ""
    @State private var id = ""
    @State private var repoPath = ""
    @State private var defaultBranch = "main"
    @State private var priority = 2
    @State private var dataPolicy: DataPolicy = .askFirst
    @State private var verifyCmd = ""
    @State private var detectedRules: [String] = []

    var body: some View { sheetBody.tweakablePopup("register-project", "Cả hộp thêm project") }


    @ViewBuilder private var sheetBody: some View {
        ZStack {
            LiquidCanvasBackground()
            VStack(alignment: .leading, spacing: 14) {
                Text("Đăng ký dự án mới")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(LiquidPalette.textPrimary(scheme))
                Text("Mọi bảng dữ liệu tách biệt theo `project_id`. Ngữ cảnh và file quy tắc không bao giờ chia sẻ giữa các dự án.")
                    .font(.system(size: 12.5))
                    .foregroundColor(LiquidPalette.textSecondary(scheme))

                VStack(alignment: .leading, spacing: 10) {
                    TextField("Tên hiển thị:", text: $name).textFieldStyle(.roundedBorder)
                        .onChange(of: name) { newVal in
                            if id.isEmpty || id == LabPaths.slugify(String(newVal.dropLast())) {
                                id = LabPaths.slugify(newVal)
                            }
                        }
                    TextField("Mã dự án (id):", text: $id).textFieldStyle(.roundedBorder)

                    HStack {
                        TextField("Đường dẫn repo:", text: $repoPath).textFieldStyle(.roundedBorder)
                        Button("Chọn thư mục...") {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            panel.allowsMultipleSelection = false
                            if panel.runModal() == .OK, let url = panel.url {
                                repoPath = url.path
                                detectedRules = SoulEvolutionParser.discoverRuleFiles(repoPath: url.path)
                                if name.isEmpty {
                                    name = url.lastPathComponent
                                    id = LabPaths.slugify(name)
                                }
                            }
                        }
                        .buttonStyle(LiquidGlassButtonStyle())
                    }

                    if !detectedRules.isEmpty {
                        Text("Tìm thấy file quy tắc: \(detectedRules.joined(separator: ", "))")
                            .font(.system(size: 12))
                            .foregroundColor(LiquidPalette.accentEmerald)
                    }

                    HStack {
                        TextField("Nhánh gốc:", text: $defaultBranch).textFieldStyle(.roundedBorder).frame(width: 140)
                        Stepper("Ưu tiên: \(priority)", value: $priority, in: 1...5)
                    }

                    Picker("Chính sách dữ liệu:", selection: $dataPolicy) {
                        ForEach(DataPolicy.allCases) { p in Text(p.label).tag(p) }
                    }

                    TextField("Lệnh kiểm (tuỳ chọn, vd: swift test):", text: $verifyCmd).textFieldStyle(.roundedBorder)
                }
                .padding(14)
                .liquidGlassCard(cornerRadius: 14)

                HStack {
                    Spacer()
                    Button("Huỷ") { dismiss() }.buttonStyle(LiquidGlassButtonStyle())
                    Button("Lưu dự án") {
                        let rules = SoulEvolutionParser.discoverRuleFiles(repoPath: repoPath)
                        var verify: [String: String] = [:]
                        if !verifyCmd.trimmingCharacters(in: .whitespaces).isEmpty {
                            verify["test"] = verifyCmd.trimmingCharacters(in: .whitespaces)
                        }
                        let proj = Project(
                            id: LabPaths.slugify(id.isEmpty ? name : id),
                            name: name,
                            repoPath: repoPath,
                            defaultBranch: defaultBranch.isEmpty ? "main" : defaultBranch,
                            rulesFiles: rules,
                            verifyCommands: verify,
                            priority: priority,
                            plugins: [],
                            dataPolicy: dataPolicy
                        )
                        store.registerProject(proj)
                        dismiss()
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || repoPath.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(24)
        }
        .frame(width: 560)
    }
}
