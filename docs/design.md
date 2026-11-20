# Soul Evolution Lab — Bản thiết kế v1 (Swift / macOS)

Cập nhật: 20/11/2026. Bản này đã viết lại hoàn toàn theo các quyết định đã chốt của chủ sở hữu (L1–L9 và Q15–Q27 trong `soul-core/docs/evolution/decisions.md`): **ứng dụng Mac gốc viết bằng Swift**, **không có job đêm của lab**, dữ liệu nằm ở `~/.soul-lab/`, đọc MySQL của Soul qua tài khoản chỉ đọc `soullab_ro`, và hỗ trợ nhiều dự án ngay từ lược đồ đầu tiên.

## 1. Tóm tắt và ranh giới

1. **Lab là gì:** ứng dụng macOS gốc (`Soul Evolution Lab.app`) đóng vai trò **mặt phẳng điều khiển** cho vòng tiến hóa của SoulCore (và về sau là các dự án khác): đọc trạng thái & git, xem bằng chứng thật từ DB chỉ đọc, theo dõi ngân sách ngày (400M token / 4.000 lượt gọi), tạo mục cải tiến, lập kế hoạch bằng `claude` hoặc `agy` (1 model hoặc giao thức 3 vòng), chạy thực thi trong worktree cô lập, đo trước/sau, xem diff và chỉ gộp khi chủ sở hữu bấm **Merge**.
2. **Lab không phải:** không phải Soul, không phải IDE (không trình soạn mã, không terminal nhúng — chỉ có nút mở VS Code và Terminal), không có job đêm của riêng lab (Soul vẫn tự phân tích ban đêm theo Q17/Q24; lab chỉ đọc và hiển thị kết quả), không tự gộp, không `git push`, không đọc `.env` của SoulCore, không khởi động lại container.
3. **Bất biến giữ nguyên (N1–N6, Q3–Q27):**
   - Mọi chuyển trạng thái quan trọng (`plan_ready → plan_approved`, `result_ready → merged/discarded`) chỉ đi qua nút bấm của chủ sở hữu.
   - Mọi gói dữ liệu gửi ra CLI (`claude`/`agy`) đều được lưu thành file nguyên bản kèm SHA-256 và bắt buộc chủ sở hữu bấm **Đã xem gói** trước khi chạy.
   - Không ghi thẳng vào `soul-core` (`state.md`, `decisions.md`…): mọi thay đổi đi qua nhánh `lab/item-<id>-<slug>` trong worktree và nút Merge.
   - Dữ liệu riêng của lab nằm ở `~/.soul-lab/` (`0700`), hoàn toàn ngoài cả hai repo.

## 2. Kiến trúc Swift (L1, L2)

Không dùng Node, không trình duyệt, không phụ thuộc gói bên thứ ba (zero external dependencies):

- **`SoulLabKit` (Swift library target, thuần Foundation + system `SQLite3`):** toàn bộ lõi nghiệp vụ, có bộ unit test chạy bằng `swift test`:
  - `LabPaths`: quản lý `~/.soul-lab/` (`lab.sqlite`, `config.json`, `secrets/mysql-ro.cnf`, `packets/`, `logs/`, `artifacts/`, `worktrees/<project_id>/`, `STOP`, `private/exams/`).
  - `LabDatabase`: SQLite (C `SQLite3` có sẵn trên macOS, WAL mode), **mọi bảng đều có `project_id`** từ migration đầu tiên (`project`, `item`, `item_event`, `evidence_ref`, `plan`, `plan_round`, `job`, `packet`, `measurement`, `result_card`, `memory_review`, `policy_event`, `setting`).
  - `SoulEvolutionParser`: đọc trực tiếp từ `soul-core`: `config/soul.php` (cấp & tiến độ), `docs/evolution/state.md`, `docs/evolution/decisions.md` (ưu tiên `git show main:docs/evolution/decisions.md`), `docs/evolution/levels.md` (7 cấp + 4 cửa cấp 3 + hash kiểm lệch), và `eval/base-suite-v1-variants.json`.
  - `GitInspector`: bọc lệnh `git -C <repo>` cho trạng thái nhánh, commit chưa push, danh sách worktree, diff stat, tạo/gỡ worktree cô lập ở `~/.soul-lab/worktrees/<project_id>/item-<id>`, và gộp an toàn (`git merge --no-ff` chỉ khi cây làm việc không trùng file bẩn). Không có `git push`.
  - `SoulMySQLClient`: đầu nối chỉ đọc tới MySQL của Soul (`127.0.0.1:13306`) qua `mysql` CLI với `--defaults-extra-file=~/.soul-lab/secrets/mysql-ro.cnf` và `SET SESSION TRANSACTION READ ONLY`. Không bao giờ đọc `.env`, bảng `memories`, `device_actions`, hay cột `conversation_turns.context`.
  - `WorkerAdapter` & `BriefBuilder` & `ImprovementEngine`:
    - `SecretMasker`: che khóa/token/mật khẩu trước khi ghi gói gửi đi.
    - `BriefBuilder`: ghép 4 khối cố định (Nguyên tắc N1–N6, Đã chốt Q3/Q4/Q7/Q8/Q14, Cấm, Báo cáo) + file quy tắc của **đúng dự án đó** (`AGENTS.md`/`CLAUDE.md`/`GEMINI.md`), cô lập tuyệt đối giữa các dự án.
    - `DataPolicyGate`: kiểm `ask_first` / `allow` / `deny_all` trước khi gọi CLI, ghi `policy_event`.
    - `ClaudeAdapter` & `AgyAdapter`: gọi `/Users/buivannin/.local/bin/claude` và `/Users/buivannin/.local/bin/agy` với môi trường đã lọc (xóa `ANTHROPIC_API_KEY` và các biến khóa để không tính tiền API ngoài gói thuê bao). Hỗ trợ lấy danh sách model động từ `agy models`, chế độ 1 model hoặc giao thức 3 vòng (Đề xuất → Phản biện → Tổng hợp), và nút **Dừng tất cả** (`~/.soul-lab/STOP` + dừng tiến trình đang chạy).
- **`SoulEvolutionLab` (SwiftUI executable target, macOS 13+):** giao diện gốc mỏng, gọi `SoulLabKit`:
  - `NavigationSplitView`: thanh bên gồm **Hộp duyệt chung** (đếm thẻ chờ sếp), danh sách **Dự án** có đèn trạng thái + nút đăng ký dự án, và các mục của dự án đang chọn.
  - Các màn hình: **Hộp duyệt chung**, **Tổng quan & Trạng thái**, **Mục cải tiến & Phòng kế hoạch**, **Bằng chứng (DB chỉ đọc)**, **Ngân sách & Hiệu năng**, **Quyết định**.
  - Thanh công cụ: trạng thái runner, đồng hồ ngân sách ngày, nút **Dừng tất cả (STOP)**, nút làm mới.

## 3. Máy trạng thái Mục cải tiến

```
draft ──(sếp: Bắt đầu sau khi Đã xem gói)──► planning
planning ──(engine: xong)──► plan_ready
plan_ready ──(sếp: Duyệt)──► plan_approved
plan_ready ──(sếp: Từ chối + ghi chú)──► draft | closed
plan_approved ──(engine: tạo worktree & chạy worker)──► working
working ──(engine: diff hợp lệ)──► measuring
measuring ──(engine: đo xong)──► result_ready
result_ready ──(sếp: Merge, chỉ khi verdict = offer)──► merged
result_ready ──(sếp: Discard)──► discarded
bất kỳ ──(sếp: Dừng)──► cancelled
working|planning|measuring ──(engine: chạm hạn mức)──► paused_limit
bất kỳ ──(engine: lỗi)──► failed
```

Mọi chuyển trạng thái ghi một dòng nối thêm vào `item_event` (append-only). Không có đường nào từ `plan_ready` sang `working` hoặc sang `merged` mà không qua nút bấm của chủ sở hữu.

## 4. Ngân sách ngày & Hạn mức (Q25, Q27, L6)

- Trần ngày mặc định của Soul: **400.000.000 token** và **4.000 lượt gọi**, tính trên **mọi** lượt gọi model trong ngày ở `model_usage` (kể cả trò chuyện, `understand`, `curator`, và việc nền).
- Chạm trần thì việc nền ngưng tới hôm sau; trò chuyện không bị chặn.
- Màn hình **Ngân sách & Hiệu năng** trong lab hiển thị đồng hồ tương tự tab *Bản thể → Ngân sách ngày* của HUD, phân tách theo `purpose`/`model`, và cho phép chỉnh ngưỡng cảnh báo / trần lưu trong `setting` của lab.

## 5. Tài khoản MySQL chỉ đọc (L7)

Chủ sở hữu chạy một lần file [sql/readonly-user.sql](../sql/readonly-user.sql) trên MySQL của SoulCore, sau đó lưu thông tin đăng nhập vào `~/.soul-lab/secrets/mysql-ro.cnf` (`chmod 600`):

```ini
[client]
host=127.0.0.1
port=13306
user=soullab_ro
password=<mật-khẩu-đã-tạo>
database=soulcore
```

Khi chưa có file này, app vẫn chạy đầy đủ Lát 1 và Lát 3, còn màn hình **Bằng chứng** và **Ngân sách** sẽ hiển thị hướng dẫn cài đặt kèm nút sao chép SQL.

## 6. Bố cục thư mục

```
soul-evolution-lab/
├─ Package.swift
├─ README.md
├─ .gitignore
├─ docs/design.md
├─ sql/readonly-user.sql
├─ scripts/build-app.sh
├─ Sources/
│  ├─ SoulLabKit/
│  │  ├─ Models.swift
│  │  ├─ LabPaths.swift
│  │  ├─ LabDatabase.swift
│  │  ├─ SoulEvolutionParser.swift
│  │  ├─ GitInspector.swift
│  │  ├─ SoulMySQLClient.swift
│  │  ├─ BriefBuilder.swift
│  │  ├─ WorkerAdapter.swift
│  │  └─ ImprovementEngine.swift
│  └─ SoulEvolutionLab/
│     ├─ SoulEvolutionLabApp.swift
│     ├─ LabStore.swift
│     ├─ Views/
│     │  ├─ ContentView.swift
│     │  ├─ InboxView.swift
│     │  ├─ OverviewView.swift
│     │  ├─ ItemsView.swift
│     │  ├─ PlanRoomSheet.swift
│     │  ├─ EvidenceView.swift
│     │  ├─ BudgetPerformanceView.swift
│     │  ├─ DecisionsView.swift
│     │  └─ RegisterProjectSheet.swift
└─ Tests/
   └─ SoulLabKitTests/
      └─ SoulLabKitTests.swift
```

## 7. Các lát đã hoàn thiện trong v1

1. **Lát 1 (Đọc file & git, đa dự án):** thanh dự án, đăng ký dự án (tự dò `AGENTS.md`/`CLAUDE.md`/`GEMINI.md`, `data_policy`), đọc `state.md`, `decisions.md`, `levels.md`, `config/soul.php`, trạng thái git (nhánh, ahead, worktree), mở VS Code / Terminal.
2. **Lát 2 (DB chỉ đọc & Ngân sách):** kết nối `soullab_ro` qua `mysql` CLI, lượt chat lỗi nguyên văn (không cột `context`), phân loại từ chối ký ức đúng/oan (lưu SQLite lab), độ tin cậy 14 ngày, độ trễ p50/p95, đồng hồ ngân sách ngày (400M / 4.000 lượt, chỉnh được), chẩn đoán gần nhất.
3. **Lát 3 (Đề xuất, lập kế hoạch, thực thi, đo, duyệt):** tạo mục cải tiến (từ tay hoặc từ lượt lỗi), Phòng kế hoạch (`claude`/`agy`, 1 model hoặc 3 vòng), xem trước gói gửi đi kèm SHA-256 & cổng *Đã xem gói*, cổng `data_policy`, duyệt/từ chối kế hoạch, thực thi trong worktree, chạy kiểm tra / bộ nền, xem diff, Merge/Discard và nút **Dừng tất cả (STOP)**.
