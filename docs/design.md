# My Lab (Soul Evolution Lab) — Bản thiết kế v1 (Swift / macOS)

Cập nhật: 20/11/2026 (mục 8 thêm 21/11 sáng, mục 9 thêm 21/11 chiều). Bản này đã viết lại hoàn toàn theo các quyết định đã chốt của chủ sở hữu (L1–L9 và Q15–Q27 trong `soul-core/docs/evolution/decisions.md`): **ứng dụng Mac gốc viết bằng Swift**, **không có job đêm của lab**, dữ liệu nằm ở `~/.soul-lab/`, đọc MySQL của Soul qua tài khoản chỉ đọc `soullab_ro`, và hỗ trợ nhiều dự án ngay từ lược đồ đầu tiên.

> **Đã đổi sau bản này:** từ 03/12/2026 lab được khởi động lại service và `git push` ở màn Vận hành & Phát hành ([ecosystem.md](ecosystem.md)), có thêm “Sửa My Lab” ([tweak.md](tweak.md)), và gọi được ba CLI `claude` / `codex` / `agy`. Các câu “không `git push`, không khởi động lại container” bên dưới chỉ còn đúng cho vòng cải tiến (ticket → worktree → Merge).

## 1. Tóm tắt và ranh giới

1. **Lab là gì:** ứng dụng macOS gốc (`My Lab.app`) đóng vai trò **mặt phẳng điều khiển** cho vòng tiến hóa của SoulCore (và về sau là các dự án khác): đọc trạng thái & git, xem bằng chứng thật từ DB chỉ đọc, theo dõi ngân sách ngày (400M token / 4.000 lượt gọi), tạo mục cải tiến, lập kế hoạch bằng `claude` hoặc `agy` (1 model hoặc giao thức 3 vòng), chạy thực thi trong worktree cô lập, đo trước/sau, xem diff và chỉ gộp khi chủ sở hữu bấm **Merge**.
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

## 8. Sửa ngày 21/11/2026 để khớp vòng cải tiến của SoulCore

Vòng cải tiến trong `soul-core/docs/evolution/state.md` là: cải tiến → đo bằng model thật → review độc lập → sửa → đo lại. Bản v1.3 chưa chạy được vòng đó. Các điểm đã sửa:

1. **Đọc kết quả đo.** `result.json` thật có dạng `runs[].rows[]` với trường `pass`; bản cũ tìm `cases`/`results` nên mọi lượt đo ra 0/0 và khoá hồi quy không bao giờ bật. Với `--repeat=N`, một ca chỉ tính đạt khi đạt ở mọi lượt. Lượt đo thiếu dấu `completed`/`run_finished` của `base-suite.php` bị từ chối.
2. **Bộ đo.** `EvalSuitePreset.soulCore` khai báo bốn bộ (script, cờ, số phút). Số đo lưu kèm tên bộ (`measurement.suite`); so sánh trước/sau tính riêng từng bộ.
3. **Khoá Merge trong lõi.** `ImprovementEngine.mergeItem` từ chối khi có ca tụt ở bất kỳ bộ nào hoặc lượt “sau” đo trên commit khác HEAD của worktree. Giao diện đọc cùng kết quả đó từ `LabStore.mergeBlockers`, tính ở luồng nền (thân view không được chạy tiến trình con: gọi `git` trong lúc vẽ gây cảnh báo vòng lặp của SwiftUI).
4. **Review độc lập.** `ImprovementEngine.runIndependentReview` (vai `review`, chỉ đọc, thư mục làm việc là worktree) lưu vào bảng `review`. Người review trùng nhà cung cấp và model với lượt `implement` gần nhất thì bị từ chối (N4). Mục vẫn ở `result_ready`; review không tự kích hoạt Code lại.
5. **Lệnh gọi `agy`.** `agy -p` lấy tham số ngay sau nó làm prompt. Bản cũ gọi `agy -p --model …`, nên `agy` in thông báo lỗi rồi thoát mã 0 và lab coi đó là câu trả lời. Nay dùng `WorkerAdapter.invocation` (prompt đứng ngay sau `-p`), và một lượt gọi chỉ tính thành công khi stdout là JSON báo thành công (`status: SUCCESS` của agy, `is_error: false` của claude).
6. **Lệnh kiểm mặc định của SoulCore.** Bỏ `smoke` (chạy trong container `app` đang chạy mã `main`, không phải mã worktree) và `base-suite` (tốn một lượt model thật trùng với nút “Đo Sau”). Thay bằng `php-lint` trong container tạm gắn worktree chỉ đọc. Dự án đang lưu đúng hai lệnh cũ được đổi tự động khi mở app. Bộ test PHPUnit chưa nằm trong lệnh kiểm.
7. **Đường dẫn cấm theo loại mục (Q33).** `BriefBuilder.forbiddenPaths(for:)`: mục loại `eval` được sửa `eval/` và `scripts/eval`; brief của mục đó có thêm khối ngoại lệ.
8. **Hạn chờ theo vai.** `implement` 3600 giây, `review` 1800 giây, các vai chỉ đọc khác 900 giây.

Mục 2 và mục 6 của bản này (danh sách màn hình và file view) mô tả bản v1.0; từ v1.1 giao diện gom về bốn màn: Tổng quan & Lộ trình, Hành trình Soul, Cải tiến & Duyệt, Cài đặt.

## 9. Vòng cải tiến như SoulCore chạy từ 21/11/2026 (bản đối chiếu và bổ sung ngày 21/11 chiều)

Nguồn đối chiếu: `soul-core/docs/evolution/state.md`, `decisions.md` (Q28–Q34), `levels.md`, `docs/operations/testing.md`, các script `scripts/eval/*.sh`, `result.json` thật trong `storage/app/private/eval/`. Mục 8 ở trên mô tả các sửa buổi sáng; mục này mô tả đủ vòng như đang chạy. Lõi nằm trong `SoulLabKit` (có test với tệp mẫu và repo git tạm), giao diện chỉ gọi lõi.

### 9.1 Vòng (8 bước)

| # | Bước | Lõi | Ai bấm |
|---|---|---|---|
| 1 | Chọn việc, mục tiêu, ngân sách; nhiều mục thì màn xác nhận (việc, loại, ngân sách, rủi ro xung đột, thứ tự gộp) | `RoundPlanner`, `PlanMeta` | sếp duyệt tất cả / một phần / không mục nào |
| 2 | Agent code trong worktree riêng rẽ từ `main` hiện tại; brief mang Q29 và các luật cố định | `ImprovementEngine.executeAndMeasure`, `BriefBuilder` | sếp ra lệnh Code |
| 3 | Đo trước (main) / sau (worktree) bằng script thật, chia đợi, kiểm “sếp trước” trước mỗi đợt | `SuiteRegistry`, `MeasurementPlanner`, `MeasurementRunner`, `OwnerFirst`, `EvalResultParser` | sếp **Xác nhận và đo** từng kế hoạch |
| 4 | Test (chỉ lỗi đã biết), khóa trần regex, bằng chứng lưu theo commit | `PhpUnitOutputParser`, `KnownFailureList`, `KeywordRatchet` | sếp bấm chạy hoặc dán kết quả |
| 5 | Review độc lập bằng `agy`, phát hiện thành danh sách, xử lý từng cái, lượt hai | `ReviewAdapter`, `ReviewStatus`, `RoundLedger` | sếp bấm Review, rồi Đã sửa / Bác kèm lý do |
| 6 | Cửa Merge, Merge, lead đo lại trên main (tách khỏi lời khai agent), gộp lần lượt | `GateEvaluator`, `mergeItem`, `syncWithMain` | sếp bấm Merge; lead bấm “Lead đo lại” |
| 7 | Xuất văn bản cho sếp/lead (Q23) | `RoundExports` | sếp sao chép |
| 8 | Cửa của cấp: ngưỡng, bằng chứng, cái gì làm nó tiến | `LevelTracking` | — |

### 9.2 Bộ đo (đọc từ `eval/`, không còn danh sách cứng)

`SuiteRegistry.load` đọc mọi `eval/*.json` có trường `suite` và danh sách `tasks`/`cases`. Với mỗi bộ: tên, số ca, `status` (`proposed`, `pending_owner_approval` hay không có = đang dùng làm chuẩn), `criteria_changes`, script chạy. Script suy từ tên bộ: `intent-suite*` → `intent-suite.sh` (nhận mã ứng dụng bằng `--app=`, giới hạn thời gian bằng biến `EVAL_MINUTES`/`EVAL_TIMEOUT`; **không** truyền `--minutes`, vì script tự thêm và `getopt` của PHP trả về mảng: lần chạy intent ngày 21/11 mất 8 lần gọi vì lỗi này), `goals-suite*` → `goals-suite.sh` (đợi 3 ca), còn lại → `base-suite.sh --suite=/app/eval/<tệp>.json`. Luôn `--judge=off`. File `*-variants.json` và các tệp không có `suite` bị bỏ qua. Chi phí điển hình lấy trung vị số lần gọi của các `result.json` đã hoàn tất (`SuiteCost`); bộ chưa từng chạy (`goals-suite-v1`) hiện “ước lượng, chưa có số đo”.

`EvalResultParser` đọc `runs[].rows[]` (base, intent), `rows[]` ở gốc (goals), và dạng cũ `cases`/`results`. Mỗi ca mỗi lượt lặp có một kết cục: `pass`, `fail`, `error` (lượt chat không hoàn tất hoặc `reason_class` có `provider`: chưa đo được) hay `skipped` (script bỏ qua vì trần). Lỗi nhà cung cấp và ca bị bỏ **không** tính là trượt. Một ca đạt ở mọi lượt đã đo mới tính là đạt; số “đạt/lượt” (ví dụ 95/102 trong báo cáo capability) cũng được giữ. Dòng tóm tắt của chính script thành chữ Việt: đề xuất ký ức (“từ chối oan 1/8 (12,5%) · nhận nhầm 0/3”), mục tiêu cấp 4, độ trễ.

### 9.3 Ca dao động

Hai nguồn, tách bạch trên màn hình. (a) *Đã thấy*: lab quét các `result.json` đã lưu; một ca đạt ở lượt này và trượt ở lượt kia trong **cùng một tệp** (cùng mã, cùng lần chạy) là dao động đã chứng minh. Trên dữ liệu thật ngày 21/11 quét ra `NOINVENT-DURATION`, `WEB-REAL-PUBLIC`, `MEM-CAL-TODAY` và cả các ca của bộ doc-export và capability (21 ca). (b) *Theo ghi chép*: danh sách của dự án, mặc định ba ca trên. Ca dao động mà tụt không bị bỏ qua và cũng không chặn cứng: cửa hồi quy báo **cần sếp quyết** (đo lại ba lần, hoặc chấp nhận kèm lý do viết ra). Ca không dao động mà tụt thì trượt cứng, không chấp nhận được.

### 9.4 Chạy đo (`MeasurementRunner`)

1. `MeasurementPlanner.makePlan` dựng kế hoạch: đợt (≤ 12 ca; goals 3), ước lượng lần gọi, mã đang đo, lệnh chính xác (`commandLines`, dùng cho màn xác nhận và chạy thử). Chưa tốn gì.
2. `MeasurementPlanner.confirm` ghi *giấy phép* gắn băm của đúng kế hoạch đó, dùng một lần. `MeasurementRunner.execute` từ chối nếu không có giấy phép khớp (có test). Giao diện chỉ có đường: “Xem kế hoạch đo” → bảng → “Xác nhận và đo”.
3. Trước đợt đầu: cả kế hoạch còn lại phải nằm trong ngân sách mục (`min(PlanMeta.callBudget, round.item_budget_calls)`) và ngày; vượt thì từ chối ngay. Trước mỗi đợt: kiểm lại, kiểm STOP.
4. Chờ: ô đo chung của cả máy (đọc thư mục khóa của `eval-lock.sh`, chỉ đọc), rồi lượt chat thật gần nhất của sếp (`SELECT TIMESTAMPDIFF(…) FROM conversation_turns` qua `soullab_ro`, chỉ đọc cột thời gian; cần ≥ 10 phút). Đọc không được = `unknown`, không bao giờ coi là yên; sếp có thể xác nhận “đang không chat” và lựa chọn đó nằm trong băm kế hoạch.
5. Chạy script thật (`bash scripts/eval/<script> …`), đọc `Kết quả lưu tại <dir>`, đọc `result.json`; thiếu dấu `completed` thì không lưu (số lần gọi đã tốn vẫn tính vào sổ). Ca chưa đo được đo bù một lần. Đợt đã xong của đúng kế hoạch đó được lưu, nên kế hoạch dừng giữa chừng chạy tiếp mà không trả tiền hai lần.
6. Sổ ngân sách ghi số lần gọi **thật** (`calls_model + calls_judge` của `result.json`) theo mục và theo ngày. Mã đang đo đổi giữa chừng thì không lưu.
7. Nút STOP giết cả container đo (nhãn `soulcore.eval=1`) khi lab đang có lượt đo; giết script thôi thì `docker run` vẫn chạy và vẫn tốn lần gọi.

Chạy test đầy đủ bị từ chối khi lab đang đo hoặc ô đo bận (Q14).

### 9.5 Cửa Merge (`GateEvaluator`)

| Cửa | Điều kiện xanh | Thiếu bằng chứng | Chấp nhận kèm lý do |
|---|---|---|---|
| `verify` | lệnh kiểm của dự án, đường dẫn cấm, HTML sinh ra | pending | không (trượt) |
| `fresh` | “sau” cùng commit với worktree; “trước” cùng commit mục rẽ nhánh | pending | không |
| `own_suite` | mọi bộ riêng: tỉ lệ đạt/lượt sau **lớn hơn** trước (N6); bằng nhau không phải “tốt hơn” | pending | pending được |
| `regression` | mọi bộ hồi quy đã đo đủ, không ca nào tụt | pending | ca dao động tụt = cần sếp quyết (được); ca thường tụt = trượt (không) |
| `tests` | PHPUnit có dòng tổng kết, chỉ lỗi trong danh sách đã biết, cùng commit | pending | pending được |
| `ratchet` | số dòng regex-từ-khóa từng file ≤ `tests/Fixtures/keyword-regex-baseline.json` của `main` (bản chuyển sang Swift của `KeywordRegexRatchetTest`, đã đối chiếu: 177 dòng trên `main` hôm nay) | pending | không |
| `review` | review độc lập của đúng mã hiện tại, khác model người code (N4), mọi phát hiện đã sửa/bác, có `PHÁN QUYẾT` hợp lệ, không reject | pending | pending được |
| `lead_remeasure` | **sau Merge**, không chặn Merge: số của lead trên main; hiện cạnh lời khai agent; thấp hơn số “sau” của agent thì đỏ | pending | — |
| khóa tùy chọn ×3 | tắt = “chưa bật”; bật mà thiếu bằng chứng = pending | | |

Dự án không có plugin tiến hóa chỉ cần cửa `verify` (các cửa khác “không áp dụng”).

### 9.6 Dữ liệu thêm (cùng `lab.sqlite`, thêm không phá)

`measurement.detail_json` (ca × lượt, số lần gọi, dòng tóm tắt, đường dẫn các `result.json`) và bảng `round_record` chỉ thêm: `permit`, `chunk`, `budget`, `evidence` (`tests`, `ratchet`, `agent_claim`, `lead_remeasure`, `prompt_size`, `criteria_ack`), `finding` và `finding_disposition` (bản ghi mới nhất thắng), `waiver`, `plan_meta`, `level_evidence`. Dòng cũ không có `detail_json` vẫn đọc và so sánh được.

### 9.7 Điều lab biết và điều lab không biết

- Đã kiểm với dữ liệu thật: hình dạng `result.json` của base/capability/memory (có `summary.proposal`), quét ca dao động, đếm khóa trần regex (khớp baseline), `php-lint` (thoát 0 với mã tốt, 124 với lỗi cú pháp), lệnh test trên worktree (một bài thật chạy được), cách gọi `agy` đúng lệnh của sếp (một lượt thật, trả chữ thuần), đầu ra PHPUnit 12.5 thật.
- Chưa kiểm được: câu SQL “lượt chat gần nhất” (chưa có `~/.soul-lab/secrets/mysql-ro.cnf` trên máy này), bộ goals (chưa từng chạy), chạy bộ test đầy đủ qua lab, giao diện (không chụp được màn hình khi chạy không đầu), vai `implement` qua lab trên SoulCore thật.
- Quyết định đang chờ sếp: ba khóa tùy chọn; ngân sách 700 lần/mục và 1.200 lần/ngày của lab (lấy theo “mốc 700” của đợt capability); có nâng lab lên chạy lệnh bằng chứng của cấp (`soul:reliability-report`) trong container của sếp hay giữ cách dán kết quả.

## 10. Phòng ý tưởng: từ dấu cộng đến lúc bắt tay vào làm (08/12/2026)

Nút «Tạo project mới» ở Nhà mở một sheet lớn bốn bước (`IdeaRoomSheet`, logic ở `SoulLabKit/IdeaRoom.swift`, chạy ở `IdeaRoomStore`).

1. **Ý tưởng**: tên, loại project, vài dòng ý tưởng; chọn người dẫn (bắt buộc) và trợ lý góp ý (tùy chọn, mặc định khác hãng người dẫn; «Góp ý sau mỗi lượt» hoặc «Chỉ khi tôi gọi»). Chưa ghi gì lên đĩa. «Khởi tạo luôn, bỏ qua bàn bạc» mở form khởi tạo cũ.
2. **Bàn**: chat bên trái, bản thiết kế bên phải (Ý tưởng, Chức năng theo đợt, Kế hoạch theo mốc, Câu hỏi mở). Người dẫn trả JSON gồm lời nhắn, lựa chọn bấm nhanh và *toàn bộ* bản thiết kế; lab gộp vào bản cũ, giữ những gì sếp đã làm (dòng đã chốt mà chữ không đổi, tick, ticket, câu trả lời). Mỗi dòng có nhãn «Đã chốt / Đang bàn / AI đề xuất»; sếp bấm nhãn để chốt hoặc mở lại. Góp ý của trợ lý có ba nút: nhận (người dẫn sửa theo), hỏi người dẫn, bỏ qua.
3. **Chốt**: xem trước bốn tệp sẽ ghi (`docs/idea.md`, `features.md`, `plan.md`, `ban-bac.md`) và các ticket; trợ lý rà lần cuối; rồi các bước khởi tạo như cũ, thêm bước «Tạo ticket» (mỗi mốc một ticket) và AI dựng nền đọc bản thiết kế.
4. **Xây dựng**: kế hoạch thành checklist. AI tự tick các việc của mốc khi ticket của mốc được gộp; việc cần người dùng thử chỉ sếp tick; sếp bỏ tick kèm ghi chú (lab không tick lại việc đó). Tick lưu trong lab, không sửa `docs/plan.md` trong repo (để cây làm việc sạch khi gộp ticket).

Mọi lượt model là lời gọi chỉ đọc từ một thư mục trống (`~/.soul-lab/ideas/work`), không gửi mã của project nào. Log trực tiếp của lượt đang chạy hiện ở đáy mỗi bước (`logs/job-idea-…`). Nháp lưu ở `~/.soul-lab/ideas/<id>.json` sau mỗi thay đổi; nháp chưa thành project hiện ở Nhà trong «Đang bàn ý tưởng», project có kế hoạch có nút «Kế hoạch x/y» trên thẻ.
