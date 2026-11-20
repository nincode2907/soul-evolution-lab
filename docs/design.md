# Soul Evolution Lab: thiết kế để sếp duyệt

Bản thiết kế 20/11/2026. **Chưa có dòng code, dependency, migration hay cấu hình nào.** Trang này là thứ sếp duyệt trước khi viết Stage 0. Nó bám các quyết định đã chốt trong `soul-core/docs/evolution/decisions.md` (N1–N6, Q1–Q3, Q11, Q14–Q19); chỗ nào là đề xuất mới thì ghi «đề xuất» và đánh mã L.

## Tóm tắt

1. **Lab là gì:** một trang web cục bộ thay việc lead làm tay hai ngày qua: giao brief cho agent, chạy bài thi, ghi kết quả, hỏi duyệt. Mỗi cải tiến là một «mục cải tiến» có vòng đời lưu bền: bằng chứng, kế hoạch, sếp duyệt, làm trong worktree, đo trước/sau, thẻ kết quả, sếp bấm Merge hoặc Discard.
2. **Lab không phải:** không phải Soul, không tự gộp, không đổi cấu hình, không khởi động lại container của sếp, không giữ bí mật hay hội thoại trong git, không thay lead khi cần phán đoán (nó chỉ gom bằng chứng và hỏi).
3. **Đêm:** Soul tự phân tích bằng lệnh và model của nó (`soul:self-diagnose`, bộ nền 20 việc). Lab chỉ là đồng hồ báo thức và người ghi chép. Sáng ra trang đầu hiện đêm qua có gì.
4. **Chọn model:** mỗi vai (chẩn đoán, đề xuất, phản biện, tổng hợp, làm, rà diff) chọn được `claude` hoặc `agy` (Gemini qua Antigravity) và model cụ thể; hoặc chạy giao thức cố định 3 vòng ra **một** thẻ kế hoạch.
5. **Đề xuất stack:** Node 24 + TypeScript (chạy thẳng, không bước build) + SQLite có sẵn trong Node, một tiến trình phục vụ web và chạy việc, một việc nặng một lúc; MySQL của Soul đọc bằng tài khoản chỉ đọc.
6. **Hạn mức** là rủi ro lớn nhất (lab, chat của Soul và chính sếp dùng chung gói): lab ghi token từng việc, ước lượng theo cửa sổ trượt, chừa dự trữ cho chat, dừng ngay khi gặp lỗi chạm trần.

7. **Nhiều dự án (yêu cầu 20/11):** cùng một ứng dụng quản mọi dự án của sếp, «mỗi dự án một luồng», thay cho việc mở nhiều cửa sổ VS Code. Cấu trúc: **lõi + dự án + plugin**. Mọi bảng có `project_id` từ ngày đầu. SoulCore là dự án đầu tiên và duy nhất ở Chặng 0–1; nó là luồng chung cộng plugin «evolution». Lab là **mặt phẳng điều khiển, không phải trình soạn thảo** (§2A).

**Sếp cần quyết 9 điều L1–L9 ở §10** (mỗi điều có đáp án đề xuất). Trước Stage 0, sếp chạy đúng một đoạn SQL tạo tài khoản chỉ đọc (§7.1).

## 1. Phạm vi và những gì sếp thấy ở ngày đầu mỗi chặng

| Chặng | Việc đầu tiên sếp thấy | Sếp phải làm |
|---|---|---|
| 0. Đêm + trang tĩnh | Sáng sau khi bật: một file HTML `~/.soul-lab/morning/2026-11-21.html` (mở bằng `open`): chẩn đoán của Soul đêm qua (nhận định, mã bằng chứng), điểm bộ nền nếu có chạy, lượt lỗi, token theo mục đích, độ trễ | Chạy SQL tạo tài khoản chỉ đọc; chạy `scripts/install-night.sh`; duyệt L1–L9 |
| 1. Lab chỉ đọc | `http://127.0.0.1:7421`: Hộp duyệt chung (đang trống), thanh dự án với một dự án SoulCore, và phần SoulCore: Sáng nay, Bằng chứng (nguyên văn lượt chat), Hiệu năng (cửa cấp 3), Hạn mức, Quyết định; màn «Đăng ký dự án» (chỉ ghi bảng `project`, chưa chạy việc cho dự án khác). Chưa có nút nào sửa gì | Chạy `node src/server.ts` hoặc cài launchd; nhập vài lần «hiệu chỉnh hạn mức» |
| 2. Phòng kế hoạch | Từ một lượt lỗi bấm «Tạo mục cải tiến», chọn model, xem gói gửi đi, bấm chạy, nhận một thẻ kế hoạch. Claude trước; `agy` sau | Duyệt/từ chối thẻ kế hoạch; chạy Role bench một lần để chốt model mặc định |
| 3. Làm, đo, duyệt | Mục đã duyệt kế hoạch tự chạy: worktree, worker, đo trước/sau (SoulCore) hoặc chạy lệnh kiểm của dự án (luồng chung), thẻ kết quả có diff và bảng điểm hoặc đạt/trượt; nút Merge/Discard; nút «Mở trong VS Code», «Mở trong Terminal» trên mỗi luồng worktree. **Luồng chung cho dự án bất kỳ có từ chặng này** | Bấm Merge/Discard; sau Merge sếp tự chạy lệnh khởi động lại worker nếu cần (lab chỉ hiện lệnh, không chạy) |
| 4. Lịch, preset, thanh menu | Preset vai theo loại mục, lịch chạy lại bộ nền, biểu tượng thanh menu báo «có việc chờ sếp»; dự án thứ hai được đưa vào **chỉ sau khi vòng SoulCore chạy trọn từ đầu tới cuối** (L9) | Chọn preset, giờ chạy, dự án thứ hai và chính sách dữ liệu của nó |

## 2. Mục cải tiến: vật thể trung tâm

### 2.1 Máy trạng thái

```
draft ──(owner: Bắt đầu, sau khi xem gói gửi đi)──► planning
planning ──(engine: job xong)──► plan_ready
plan_ready ──(owner: Duyệt)──► plan_approved
plan_ready ──(owner: Từ chối + ghi chú)──► planning (phiên bản kế hoạch +1) | closed
plan_approved ──(engine: giành khóa việc nặng)──► working
working ──(engine: worker xong, diff không rỗng)──► measuring
measuring ──(engine: đo xong)──► result_ready
result_ready ──(owner: Merge)──► merged      (chỉ khi verdict = offer)
result_ready ──(owner: Discard)──► discarded
result_ready ──(owner: Làm lại có góp ý, tối đa 2 lần)──► working
bất kỳ ──(owner: Dừng)──► cancelled
working|planning|measuring ──(engine: chạm hạn mức)──► paused_limit ──(owner: Tiếp tục)──► trạng thái cũ
bất kỳ job ──(engine: lỗi không khắc phục)──► failed ──(owner: Thử lại | Đóng)
```

| Ai | Được chuyển |
|---|---|
| **Sếp (chỉ nút bấm trên trang)** | `draft→planning`, `plan_ready→plan_approved/rejected`, `result_ready→merged/discarded/làm lại`, `paused_limit→tiếp tục`, `→cancelled`, `failed→thử lại/đóng` |
| **Engine (mã của lab)** | Mọi bước còn lại, chỉ khi job trả kết quả hợp lệ hoặc hết hạn |
| **Model/worker** | Không chuyển trạng thái nào. Nó chỉ trả văn bản/JSON/diff; engine kiểm rồi mới chuyển |

Quy tắc cứng: không đường nào từ `plan_ready` tới `working` mà không qua nút Duyệt; không đường nào tới `merged` mà không qua nút Merge; Merge bị khóa khi `verdict = not_offered` (§2.4). Mọi lần đổi trạng thái là một dòng nối thêm; không sửa dòng cũ (cùng tinh thần `evolution_entry_events`).

### 2.2 Lưu gì ở mỗi bước (đóng trình duyệt hay tắt máy không mất gì)

Mọi trạng thái nằm trong SQLite của lab (§4.2) và file trong `~/.soul-lab/`; trình duyệt chỉ là cửa sổ. Việc chạy là tiến trình tách rời (`detached`) ghi log ra file, nên đóng tab hay khởi động lại server không giết nó.

| Bước | Ghi vào |
|---|---|
| Bằng chứng | `evidence_ref` kèm **ảnh chụp nguyên văn** (lượt có thể bị dọn trong DB của Soul) |
| Gói gửi đi (bản xem trước) | `packet`: file đúng từng byte sẽ gửi, `sha256`, `preview_ack_at` (sếp đã xem) |
| Kế hoạch | `plan`, `plan_round` (từng vòng: vai, provider, model, JSON trả về), `job` |
| Duyệt | `item_event` (ai, lúc nào, hash thẻ kế hoạch đã duyệt, trần token đã duyệt) |
| Làm | `job` (argv không chứa bí mật, `session_id`, pid, log), worktree, nhánh `lab/item-<id>-<slug>` |
| Đo | `measurement` trước và sau (điểm từng việc, token, thời gian, commit), file `result.json` gốc |
| Thẻ kết quả | `result_card` (diff stat, file patch, verdict, lý do), `artifact` |
| Merge/Discard | `item_event`, `result_card.decision`, commit gộp; worktree gỡ |

**Khởi động lại máy giữa chừng:** lúc lên, engine đối chiếu `job` đang `running`: pid còn sống thì gắn lại vào log; pid chết và chưa có kết quả thì đánh `interrupted`; với `claude` có `session_id` được đặt trước (`--session-id`) nên có thể nối tiếp (`--resume`), với `agy` nối bằng `--conversation <id>` nếu lấy được id (chưa kiểm). Vòng kế hoạch lưu từng vòng riêng, nên nối tiếp là chạy vòng kế.

### 2.3 Giao thức 3 vòng (cố định)

| Vòng | Vai | Model | Đầu ra (JSON theo schema) |
|---|---|---|---|
| 1 | Người đề xuất | model A (sếp chọn) | `plan_v1`: mục tiêu, giả thuyết và điều kiện bác bỏ, file định sửa, cách kiểm, rủi ro, ước token |
| 2 | Người phản biện | model B **khác provider nếu có** (`agy` khi A là `claude`, ngược lại); chỉ Claude thì khác model và khác lời nhắc, ghi rõ «độc lập yếu» | danh sách phản biện (mức, bằng chứng, đề nghị), phán quyết `accept|revise|reject` |
| 3 | Người tổng hợp | model A | `plan_card`: kế hoạch cuối; mỗi phản biện có trả lời `chấp nhận|bác` kèm lý do (không được bỏ qua phản biện nào); mục «còn bất đồng» cho sếp |

Không lặp thêm vòng. Nếu phản biện phán `reject: thiếu bằng chứng`, thẻ ghi rõ và sếp chọn: quay về Bằng chứng, hoặc duyệt có điều kiện. Chạy «một model» thì chỉ có vòng 1 và thẻ kế hoạch là `plan_v1`.

### 2.4 Điều kiện đưa Merge (verdict)

`offer` chỉ khi: (a) các việc mới của mục đều đạt; (b) bộ nền không tụt: điểm sau ≥ điểm trước và không việc nào từ đạt thành trượt (Q11, N6); (c) người chấm khác model với người làm (N4); (d) rà diff bằng model khác không có phát hiện mức chặn; (e) diff không chạm danh sách cấm (§6.2). Còn lại `not_offered` kèm lý do, sếp vẫn thấy toàn bộ số đo. Dao động: việc đổi trạng thái được đo lại 2 lần (`--repeat=2` có sẵn trong bộ nền), kết quả khác nhau thì ghi «không phân biệt được với dao động» và không tính là cải thiện.

### 2.5 `state.md`, `decisions.md`, `lead-log.md` thành đầu ra của lab

| File hôm nay | Trong lab | Cách sinh |
|---|---|---|
| `state.md` (ghi đè mỗi phiên) | Khung nhìn «Trạng thái» sinh từ: mục đang mở theo trạng thái, số đo mới nhất, câu hỏi chờ sếp, đêm vừa qua | Mẫu có chỗ trống; không viết tay. Stage 1: nút «Sao chép markdown». Stage 3: «Xuất vào soul-core» thành **một mục cải tiến** (nhánh `lab/state-<ngày>`) qua đúng nút Merge, không bao giờ ghi thẳng `main` |
| `decisions.md` (nối thêm) | Bảng `decision` đọc từ `git show main:docs/evolution/decisions.md` (không đọc cây làm việc đang sửa dở). «Thêm quyết định» tạo bản nháp có mã kế tiếp (Q20…) | Cũng xuất qua mục cải tiến; dòng cũ bất biến, đổi ý thì thêm dòng «thay Qn» |
| `lead-log.md` (nối thêm) | Dòng thời gian = `item_event` + `night_run` + `measurement` | Sinh bản xem theo ngày; xuất theo cùng đường |

Lab **kiểm lệch**: giữ hash của `levels.md` mà `config/gates.level3.json` sao ngưỡng; hash đổi thì trang Hiệu năng hiện cảnh báo «ngưỡng có thể đã đổi, kiểm lại».

## 2A. Nhiều dự án: lõi, dự án, plugin

### 2A.1 Cấu trúc

| Lớp | Là gì | Ở chặng nào |
|---|---|---|
| **Lõi** | Sổ dự án, mục cải tiến và máy trạng thái (§2), hàng việc và bộ lập lịch, bộ điều hợp `claude`/`agy`, hạn mức, worktree, thẻ kết quả, Hộp duyệt chung | 0–3 (chung cho mọi dự án) |
| **Dự án** | Một dòng trong bảng `project`; không có mã riêng | Dòng SoulCore ngay từ Chặng 1; dự án khác từ L9 |
| **Plugin** | Mã thêm cho một loại dự án: màn hình, bộ thu dữ liệu, phép đo | `evolution` (SoulCore) thiết kế đủ ở tài liệu này; `review` chỉ gọi tên, chưa thiết kế |

Luồng chung cho **mọi** dự án (đúng vòng đời §2, chỉ thay phần đo): nhiệm vụ → kế hoạch (một model hoặc 3 vòng) → sếp duyệt → làm trong worktree **của repo đó** → chạy các lệnh kiểm của dự án (test/lint/build) → thẻ kết quả (diff + đạt/trượt từng lệnh) → Merge/Discard. Khác biệt của SoulCore chỉ là plugin `evolution` thêm: dữ liệu chạy đêm, bằng chứng từ DB chỉ đọc, bộ nền trước/sau thay cho «lệnh kiểm», cửa cấp, hòm biến thể, sổ quyết định (§3, §5, §8). Mọi thứ ở §2–§9 nói về SoulCore vẫn đúng; chỗ nào nói «mục» thì mục thuộc về một dự án.

Plugin `review` (gọi tên): một model đọc một repo hoặc một nhánh và trả danh sách phát hiện có thứ tự ưu tiên; mỗi phát hiện bấm một nút thành nhiệm vụ của dự án đó. Chưa thiết kế gì thêm.

### 2A.2 Sổ dự án (bảng `project`)

| Cột | Ý nghĩa |
|---|---|
| `id`, `name` | mã ngắn (`soulcore`) và tên hiện |
| `repo_path`, `default_branch` | đường dẫn repo trên máy, nhánh gốc (`main`) |
| `rules_files` | các file quy tắc tìm thấy trong repo (`AGENTS.md`, `CLAUDE.md`, `GEMINI.md`), danh sách đọc từ chính repo khi đăng ký; lab **chèn nội dung** chúng vào brief của dự án đó (và chỉ dự án đó) |
| `verify_commands` | lệnh kiểm có tên: `test`, `lint`, `build`, mỗi lệnh có thư mục chạy và hạn giờ. Lab chỉ chạy đúng các lệnh này, không phải lệnh worker đưa ra |
| `priority` | 1–5, dùng để xếp hàng và tạm dừng (§2A.4) |
| `plugins` | danh sách plugin bật (`["evolution"]`) |
| `data_policy` | chính sách dữ liệu (§2A.5); mặc định `ask_first` |
| `enabled`, `created_at` | |

**Mọi bảng của lab (§4.2) có cột `project_id`** từ migration đầu tiên, kể cả `item`, `job`, `packet`, `measurement`, `metric_daily`, `quota_event`, `variant`, `decision`, `night_run`, `lock`. Thêm cột này sau khi đã có dữ liệu thì phải di trú; làm ngay từ đầu thì không tốn gì. Chặng 0–1 chỉ có một dòng (`soulcore`) và mọi truy vấn đã lọc theo `project_id`.

### 2A.3 Giao diện nhiều dự án

```
┌ Thanh dự án ┐  ┌ Hộp duyệt chung (trang đầu) ───────────────────────────────────────┐
│ ● soulcore  │  │ Chờ sếp (3):                                                        │
│   ◐ dự-án-B │  │  soulcore  #12 Thẻ kế hoạch «Tra web nêu nguyên nhân»   [Mở] [Duyệt]│
│   ○ dự-án-C │  │  soulcore  #11 Kết quả: bộ nền 15→17, OFFER              [Mở]       │
│   ✕ dự-án-D │  │  dự-án-B   #3  Thẻ kế hoạch «Thêm bộ lọc ngày»          [Mở]       │
│ [+ Đăng ký] │  │ Đang chạy (1) · Hỏng (0) · Sáng nay của SoulCore ▸ (đêm qua có 4 nhận định) │
└─────────────┘  └─────────────────────────────────────────────────────────────────────┘
```

- **Đèn trạng thái mỗi dự án:** chạy (đang có việc), chờ sếp (có thẻ cần duyệt: nổi nhất), hỏng (việc `failed` chưa xử lý), rảnh. Một dự án chỉ hiện một đèn, theo thứ tự ưu tiên chờ sếp > hỏng > chạy > rảnh.
- **Trang đầu là Hộp duyệt chung:** mọi thứ cần sếp bấm, từ mọi dự án, mới nhất ở trên. Trang «Sáng nay» của Soul (§3.1) trở thành **mục SoulCore** trong hộp này (một thẻ gập mở được), không còn là trang đầu.
- **Rồi tới màn của từng dự án:** bảng mục (§3.3) lọc theo dự án; plugin `evolution` thêm các màn Bằng chứng, Hiệu năng, Biến thể, Quyết định, Hạn mức chỉ cho dự án có plugin đó.
- **Hai nút trên mỗi luồng worktree:** «Mở trong VS Code» chạy `open -a "Visual Studio Code" <worktree>` và «Mở trong Terminal» chạy `open -a Terminal <worktree>`. Trên máy này có `Visual Studio Code.app`, `Terminal.app`, `iTerm.app`; lệnh `code` **không** có trên PATH nên dùng `open -a` (chưa chạy thử; Chặng 3 thử). Lab chỉ mở; không chờ, không đọc gì từ cửa sổ đó.
- **Lab là mặt phẳng điều khiển, không phải trình soạn thảo.** Không có trình soạn mã, không có terminal nhúng, không có giao diện git ngoài xem diff và Merge/Discard. Sếp muốn sửa tay thì bấm hai nút trên và dùng công cụ quen thuộc.

### 2A.4 Bộ lập lịch toàn cục

| Quy tắc | Giá trị đề xuất |
|---|---|
| Việc nặng (chạy Docker hoặc test: bộ nền, lệnh kiểm có container, `self-diagnose` đêm) | tối đa **1** trên toàn máy, mọi dự án |
| Việc nhẹ (kế hoạch, phản biện, rà soát: chỉ gọi model, không Docker) | tối đa **1** cùng lúc, chạy song song với **một** việc nặng được; không hơn |
| Lý do | Docker engine trên máy này từng sập khi tải song song (Q14, `state.md`); và hạn mức |
| Thứ tự lấy việc | ưu tiên dự án (`priority`) rồi tuổi việc; việc sếp vừa bấm «Chạy» đi trước việc đêm/lịch |
| Dự trữ chat Soul | **trước mọi thứ**: dự trữ 30% (§8.3) không dự án nào được dùng, kể cả SoulCore |
| Tạm dừng theo hạn mức | khi một provider đã dùng gần hết cửa sổ (≥ `trần × (1 − dự trữ) − ước(việc kế)`), việc của **dự án ưu tiên thấp tạm dừng trước**, rồi mới tới dự án cao hơn; việc đang chạy không bị giết mà chờ xong; việc bị hoãn vào hàng với nhãn «chờ hạn mức» |
| Dừng khẩn | Nút Dừng tất cả/tệp `STOP` áp dụng toàn cục (§7.5); có thêm «Dừng dự án này» |

### 2A.5 Tách biệt và riêng tư theo dự án

- **Cô lập ngữ cảnh.** Việc của dự án X chỉ thấy repo/worktree của X và file quy tắc của X (cwd là worktree của X; không `--add-dir` sang dự án khác). **Không có gì của dự án này được đưa vào brief của dự án khác**: không bài học chung, không ví dụ chéo, không «mục tương tự bên dự án kia». Bộ dựng gói gửi đi (§7.3) nhận `project_id` và chỉ đọc dữ liệu của nó; có test kiểm.
- **Chỉ SoulCore có đầu nối DB chỉ đọc.** Đầu nối `soul.ts` thuộc plugin `evolution`; dự án không bật plugin này không có cách nào chạm MySQL. Mật khẩu `soullab_ro` chỉ được nạp cho plugin này.
- **Worktree theo dự án:** `~/.soul-lab/worktrees/<project_id>/item-<id>`. Nhánh `lab/item-<id>-<slug>` trong repo của dự án.
- **Chính sách dữ liệu theo dự án** (`project.data_policy`), vì có repo thuộc nơi sếp làm việc và có thể không được phép đưa lên gói AI cá nhân. **Lab bắt sếp chọn từng dự án, không đoán.**

| Giá trị | Nghĩa |
|---|---|
| `ask_first` (**mặc định**) | Lần gửi đầu tiên của dự án bị chặn: hộp thoại nêu «mã của dự án này sẽ gửi tới <provider/model>; đây là gói <Max/Pro>»; sếp chọn `allow` cho đúng provider/model đó, hoặc `deny`. Chọn xong lưu lại, từng provider/model một |
| `allow:[claude, agy]` hoặc theo model | chỉ các provider/model được liệt kê nhận mã của dự án này |
| `deny_all` | dự án vẫn được đăng ký và xem diff, nhưng lab **không bao giờ** tạo việc gọi model cho nó (chỉ mở VS Code/Terminal, chạy lệnh kiểm nội bộ) |

Quy tắc: kiểm chính sách ở **bộ điều hợp**, trước khi spawn CLI, không chỉ ở giao diện. Đổi provider/model giữa chừng mà chưa được phép thì việc bị chặn. Mỗi lần cho phép/chặn là một dòng `item_event`/`policy_event` (ai, lúc nào, provider/model). Lab không biết repo nào là của cơ quan; việc đó sếp phán đoán và chọn.

## 3. Màn hình (phác thảo chữ)

Khung chung: **thanh dự án** bên trái (đèn trạng thái, §2A.3); **Hộp duyệt chung** là trang đầu. Trong một dự án có dải: `[Mục] [Sáng nay] [Bằng chứng] [Hiệu năng] [Hạn mức] [Biến thể] [Quyết định]` (các màn của plugin `evolution` chỉ hiện cho dự án có plugin đó). Bên phải mọi trang: chấm trạng thái runner, hạn mức còn (hoặc «chưa hiệu chỉnh»), nút **Dừng tất cả** (§7.5). Các mục 3.1–3.9 dưới đây là màn của **SoulCore** (luồng chung của dự án khác chỉ dùng bảng mục 3.3, Phòng kế hoạch 3.4 và thẻ kết quả 3.5, thay bảng điểm bộ nền bằng đạt/trượt từng lệnh kiểm).

### 3.1 Sáng nay (mục SoulCore trong Hộp duyệt chung)

```
Đêm 20→21/11 · 02:30–02:51 · chạy xong · 312k token (Soul) · không có cảnh báo
┌ Soul tự phân tích (soul:self-diagnose, haiku, 14 ngày) ───────────────┐
│ 4 nhận định · ưu tiên: f1 tra web hỏng 5/6 lần · f2 … · f3 …          │
│ f1 [turn:581 tool_call:210 research_call:131]  [Tạo mục cải tiến]      │
└────────────────────────────────────────────────────────────────────────┘
Bộ nền 20 việc: 15/20 (đêm trước 15/20) · main ở 2102af8 · [xem từng việc]
Lượt lỗi 24h: 3/41 (context_too_large 0, provider 2, khác 1)     [Bằng chứng →]
Đề xuất ký ức mới: 4 (2 chờ sếp, 1 từ chối: lý do «…») [phân loại oan/đúng]
Ca thiếu năng lực mới: 1 «xuất file ra máy» (reflection_case #88)
Lỗi tra web/công cụ: tra_cuu_web 5/6 lỗi (unsupported 4)
Độ trễ chat: p50 14,8 s · p95 61 s · Token theo mục đích: chat 120k · diagnosis 56k · bench 140k
Cấp 3: 2/4 cửa đang trên ngưỡng · [Hiệu năng →]
```

### 3.2 Bằng chứng

```
Bộ lọc: [lỗi] [có phản hồi xấu] [bị gắn cờ bởi self-diagnose] [7 ngày ▾]
 #581  20/11 21:14  failed(provider_unavailable)  elapsed 120 s
   Sếp: "giá vàng hôm nay"            (nguyên văn)
   Soul: "Em chưa tra được …"          (nguyên văn)
   Liên kết: model_usage×2 · tool_call tra_cuu_web error · research_call 131 unsupported
 ☑ chọn  ☐ chọn  ...                              [Tạo mục cải tiến từ 2 mục đã chọn]
```
Cột `context` của lượt (chứa ký ức đã nạp) **không** hiển thị và không đọc được (§7.1).

### 3.3 Bảng mục cải tiến

Cột theo trạng thái: `Nháp | Đang lập kế hoạch | Chờ sếp duyệt KH | Đang làm/đo | Chờ sếp duyệt kết quả | Đã gộp/bỏ`. Thẻ: tiêu đề, loại, nguồn bằng chứng, token đã dùng, tuổi. Cột «Chờ sếp» tô nổi và là thứ biểu tượng thanh menu đếm.

### 3.4 Phòng kế hoạch

```
Mục #12 «Tra web: nêu nguyên nhân khi hỏng»        Chế độ: (•) Giao thức 3 vòng  ( ) Một model
 Vai            Provider  Model                         Mức   Ước token  Đã đo (Role bench)
 Đề xuất        [claude▾] [sonnet ▾]                    [med] ~30k       điểm 7/10 · 41 s
 Phản biện      [agy   ▾] [gemini-4-neon-high ▾]        (id)  ~25k       chưa đo
 Tổng hợp       [claude▾] [sonnet ▾]                    [med] ~35k       
 Hạn mức: dự trữ chat 30% giữ nguyên · còn đủ · [Xem gói gửi đi (3 file, 41 KB)]
 [Chạy]   (không chạy được nếu chưa bấm «Đã xem gói»)
Vòng 1 ✔ plan_v1  → Vòng 2 ✔ 5 phản biện (2 mức cao)  → Vòng 3 ▶ đang chạy… (log trực tiếp)
Thẻ kế hoạch: mục tiêu · giả thuyết/bác bỏ · file · cách kiểm · rủi ro · còn bất đồng · trần token
 [Duyệt]  [Từ chối + ghi chú]  [Sửa trần token]
```

### 3.5 Kết quả

```
Mục #12 · nhánh lab/item-12-web-error · base 2102af8 · verdict: OFFER (hoặc NOT OFFERED: lý do)
Bộ nền (trước → sau, worker haiku, người chấm sonnet, lặp 2):
 việc                 trước  sau
 WEB-REAL-PUBLIC      trượt  đạt   ▲
 FOLLOW-CONSENT       trượt  trượt
 … 20 dòng …          Tổng 15/20 → 17/20   (không việc nào đạt→trượt)
Việc mới của mục: 3/3 đạt · Rà diff (agy): 0 chặn, 2 gợi ý
Diff: 4 file, +86 −12 [mở patch] · Token: worker 410k, đo 590k · Thời gian 38 phút
Sau Merge sếp tự chạy: docker compose restart worker   (lab chỉ hiện lệnh, không chạy)
[Merge]  [Discard]  [Làm lại + góp ý (còn 2)]
```

### 3.6 Hiệu năng

Bảng cửa cấp 3 (số đo / ngưỡng / sparkline 14 ngày): tỉ lệ chat thành công, từ chối ký ức oan, điểm bộ nền, công cụ dùng thật (đếm theo công cụ), cộng độ trễ p50/p95 và token. Phần «điểm 25/cửa» trong `levels.md` là chấm tay của lead: lab hiện số đo và cờ đạt/chưa, **không tự cho điểm** (ô điểm do sếp/lead nhập, lưu trong `gate_manual`; «có model dự phòng» cũng là ô nhập tay).

### 3.7 Hạn mức

```
Claude (gói Max)   cửa sổ 5 giờ: lab 180k + Soul 95k (đơn vị quy đổi) · hiệu chỉnh gần nhất: 20/11 09:10 «62%»
                   trần ước: 480k (độ tin cậy: thấp, 1 điểm) · dự trữ chat 30% · 7 ngày: 2,1M
Gemini (gói Pro)   agy: 6 việc hôm nay · token: không rõ (chưa kiểm JSON) · sự kiện chạm trần: 0
Theo việc:  #12 plan r1 31k · r2 24k · r3 36k · implement 410k · đo 590k
Theo ngày:  cột chồng theo provider / theo mục đích (lab, Soul chat, bench)
Sự kiện chạm trần: 20/11 14:02 claude job#41 «…» → tạm dừng 60 phút
[Nhập hiệu chỉnh: đang dùng __% ]   [Đổi dự trữ]   [Ping nhỏ để thử còn hạn mức không]
```

### 3.8 Hòm biến thể (Q11)

Đọc `eval/base-suite-v1-variants.json` (25 biến thể đang chờ). Mỗi dòng: ca hạt giống, tình huống viết lại, kiểm tra xác định đề xuất, [Duyệt] [Từ chối] [Sửa]. Duyệt không tự nạp vào bộ nền: tạo mục cải tiến loại `eval` để đưa vào `eval/` qua Merge (bộ nền thay đổi là việc có hậu quả).

### 3.9 Quyết định

Bảng chỉ đọc N1–N6, Q1–Q19 (đọc từ `main`), tìm kiếm, và «Thêm quyết định» (bản nháp, xuất theo §2.5).

## 4. Kiến trúc

### 4.1 Stack đề xuất: Node 24 + TypeScript + SQLite có sẵn (L1)

| Tiêu chí | Laravel | **Node/TS + `node:sqlite`** | Python/FastAPI |
|---|---|---|---|
| Chạy trên máy host (cần `git`, `claude`, `agy`, `docker`, launchd) | **PHP không có trên host** (`which php` rỗng; Soul chạy trong Docker). Lab Laravel lại phải vào Docker rồi gọi ngược ra host | Node 24 có sẵn (`v24.21.0`, nvm) | Python 3.14 có |
| Spawn tiến trình dài, stream log ra trang | Phải qua queue worker, chen với Docker vốn từng sập vì tải | `child_process` + SSE chuẩn của Node, không thư viện | Làm được (asyncio) |
| Sống qua khởi động lại | Cần worker, supervisor | Một tiến trình, tiến trình con `detached` | Tương tự Node |
| Dependency | Hàng trăm gói | ≤3 gói runtime (đề xuất: `mysql2`; còn lại dùng thư viện chuẩn) | FastAPI + uvicorn + driver |
| Trùng công cụ với soul-core | Cùng ngôn ngữ nhưng khác môi trường chạy | `scripts/*.mjs` của soul-core đã dùng Node trên host | Mới |

Đã thử trên máy này: `node file.mts` chạy TypeScript trực tiếp và `import 'node:sqlite'` dùng được, không cần bước build. Kiểm kiểu bằng `tsc --noEmit` (dev dependency, tùy chọn). Web: `node:http` thuần hoặc một router rất nhỏ (chốt ở Stage 1); giao diện là HTML dựng phía server + một ít JS thường + `EventSource` cho log. Không React, không bundler.

Nhược điểm nói thẳng: `node:sqlite` còn đánh dấu thử nghiệm (đổi API được); lớp truy cập đóng gói trong một file để thay được bằng `better-sqlite3` nếu cần.

### 4.2 Dữ liệu của lab: SQLite ở `~/.soul-lab/lab.sqlite` (L2)

Ngoài cả hai repo, thư mục `0700`. Sao lưu: file đơn, chép tay hoặc Time Machine. **Mọi bảng dưới đây có thêm cột `project_id` (khóa ngoại tới `project`)** ngay từ migration đầu (§2A.2); bảng bổ sung ở cuối: `project` (§2A.2) và `policy_event` (project_id, provider, model, decision `allow|deny`, by, at).

```
~/.soul-lab/
  lab.sqlite
  config.json            # đường dẫn soul-core, giờ đêm, trần, dự trữ (không bí mật)
  secrets/mysql-ro.cnf   # 0600: user, host, port, password của tài khoản chỉ đọc
  packets/ logs/ artifacts/ night/ morning/ worktrees/<project_id>/
  private/exams/         # 0700: nhãn bài thi (chuyển ra từ storage/app/private/eval/…)
```

| Bảng | Cột chính |
|---|---|
| `item` | id, slug, title, kind (`fix|capability|data|eval|doc`), state, base_commit, branch, worktree_path, current_plan_id, created_at, updated_at, closed_at |
| `item_event` (chỉ nối thêm) | id, item_id, at, from_state, to_state, actor (`owner|engine|job:<id>`), note, payload_hash |
| `evidence_ref` | item_id, ref (`turn:581`), type, snapshot_json (nguyên văn), added_at |
| `plan` | id, item_id, version, mode (`single|protocol`), status, card_json, card_hash, approved_at, token_cap |
| `plan_round` | plan_id, round (1–3), role, provider, model, effort, job_id, packet_id, output_json |
| `job` | id, item_id, kind, state (`queued|running|paused_limit|succeeded|failed|cancelled|interrupted`), provider, model, effort, plan_consumed, plan_source (`known|assumed|unknown`), cwd, argv_json, packet_id, session_id, pid, started_at, ended_at, exit_code, error_class, tokens_in, tokens_out, tokens_cache_read, tokens_cache_write, usage_unit (`tokens|requests|unknown`), cost_notional, log_path |
| `packet` | id, job_id, kind, path, sha256, bytes, preview_ack_at, sent_at |
| `measurement` | id, item_id, phase (`before|after`), suite, suite_version, commit, worker_model, judge_model, score, total, per_case_json, tokens, duration_ms, result_path |
| `result_card` | item_id, diff_stat_json, patch_path, verdict (`offer|not_offered`), reasons_json, decision (`merge|discard|retry`), decided_at, merge_commit |
| `metric_daily` | day, metric, value, n, detail_json |
| `night_run` | id, date, started_at, ended_at, status, steps_json, tokens, skipped_reason |
| `quota_event` | id, at, provider, plan, kind (`limit_hit|calibration|ping|reset_seen`), job_id, detail |
| `quota_calibration` | at, plan, percent_used, window_hours, known_units_at_time |
| `variant` | id, suite, source_case, payload_json, status (`pending|approved|rejected`), decided_at |
| `decision` / `decision_draft` | code, date, text, source_commit, supersedes / draft_text, created_at |
| `role_bench` | id, provider, model, effort, task_id, score, tokens, duration_ms, run_at |
| `gate_manual` | gate, field, value, set_by, set_at |
| `setting`, `lock` | key/value; name, pid, heartbeat_at (khóa «một việc một lúc») |

### 4.3 Tiến trình và hàng việc

- Một tiến trình `src/server.ts` chạy dưới launchd (`KeepAlive`): web + runner. Trang chỉ ghi lệnh (nút bấm) vào SQLite; runner đọc và làm.
- **Toàn cục, mọi dự án: một việc nặng và tối đa một việc nhẹ** (hai khóa `lock` có heartbeat: `heavy`, `light`; việc nặng còn kiểm `docker ps --filter label=soulcore.eval=1` như `base-suite.sh` đã làm). Việc nặng = chạy Docker/test; việc nhẹ = chỉ gọi model, không Docker. Lý do: Docker từng sập vì tải song song (Q14) và hạn mức. Thứ tự lấy việc, ưu tiên dự án và tạm dừng theo hạn mức: §2A.4. Cổng chính sách dữ liệu của dự án (§2A.5) kiểm trước khi spawn.
- Tiến trình con `detached`, stdout/stderr ra `logs/job-<id>.log`; runner đọc đuôi file để phát SSE. Server chết thì việc vẫn chạy, lên lại gắn vào.
- Trước mỗi việc: cổng hạn mức (§8.3), kiểm worktree sạch, kiểm Docker lên. Sau mỗi việc đọc-chỉ: kiểm `git status --porcelain` rỗng; khác rỗng thì việc `failed` («vai chỉ đọc đã sửa file»).
- Môi trường tiến trình con được lọc: chỉ `PATH`, `HOME`, `LANG`. **Xóa `ANTHROPIC_API_KEY` và mọi biến khóa** để CLI không âm thầm tính tiền API thay vì gói thuê bao. Không truyền `.env` của soul-core.

### 4.4 Hai bộ điều hợp worker, một giao diện

```ts
interface WorkerAdapter {
  id: 'claude' | 'agy';
  probe(): Promise<{ installed: boolean; version?: string; loggedIn?: boolean }>;
  listModels(): Promise<ModelOption[]>;       // lấy từ chính CLI, §4.5
  run(req: RunRequest): Promise<RunResult>;   // một lời nhắc, không tương tác
}
type Role = 'diagnose'|'propose'|'critique'|'synthesise'|'implement'|'review';
interface RunRequest { role: Role; model: string; effort?: string; brief: string;
  cwd: string; access: 'read'|'worktree-edit'; outputSchema?: object; timeoutMs: number;
  sessionId?: string; resume?: boolean; logPath: string; }
interface RunResult { ok: boolean; text?: string; json?: unknown;
  usage: { in?: number; out?: number; cacheRead?: number; cacheWrite?: number; unit: 'tokens'|'requests'|'unknown' };
  durationMs: number; sessionId?: string; limit?: { suspected: boolean; resumeAfter?: string }; rawPath: string; }
```

#### Đã kiểm trên máy này (chạy `--help`, không chạy lời nhắc nào)

| CLI | Cờ thấy trong `--help` |
|---|---|
| `claude` 2.1.329 (`/Users/buivannin/.local/bin/claude`) | `-p/--print`; `--model <model>` (bí danh `fable`, `opus`, `sonnet` hoặc tên đầy đủ); `--effort <low|medium|high|xhigh|max>`; `--output-format text|json|stream-json`; `--input-format text|stream-json`; `--json-schema`; `--permission-mode acceptEdits|auto|bypassPermissions|manual|dontAsk|plan`; `--permission-prompts host|none`; `--allowedTools/--allowed-tools`, `--disallowedTools`; `--tools <list>` (`""` = không công cụ); `--add-dir`; `--restricted`; `--safe-mode`; `--no-session-persistence`; `--session-id <uuid>`; `-r/--resume`; `--max-budget-usd`; `--fallback-model`; `--system-prompt`, `--append-system-prompt`; `--setting-sources`; `--strict-mcp-config`; `--include-partial-messages`; `--bare`; `--dangerously-skip-permissions`. Không có lệnh `claude models`. |
| `agy` 1.5.13 (`/Users/buivannin/.local/bin/agy`) | `-p/--print` (một lời nhắc không tương tác); `--model`; `--effort low|medium|high|xhigh|max`; `--output-format text|json|stream-json`; `--input-format text|stream-json` (stream-json cần output stream-json); `--json-schema` (chuỗi hoặc đường dẫn file); `--mode accept-edits|auto|plan`; `--add-dir`; `--sandbox` («terminal restrictions»); `--print-timeout` (mặc định 0 = chờ tới hết lượt); `--conversation <id>`, `-c/--continue`; `--project`; `--settings`; `--disable-slash-commands`; `--dangerously-skip-permissions`; lệnh con `models`, `mcp`, `agents`. |

`--bare` của `claude` bị loại: help nói nó **không bao giờ đọc OAuth/keychain** (chỉ `ANTHROPIC_API_KEY`), nên không dùng được với đăng nhập gói Max.

#### Chưa kiểm (phải đo ở lần gọi hiệu chuẩn đầu tiên của Stage 2, lưu nguyên JSON thô)

- Tên trường token trong JSON của `claude -p --output-format json` và của `agy -p --output-format json`. Từ hiểu biết về SDK của Claude, kết quả có `usage`, `session_id`, `duration_ms`, `total_cost_usd`, `is_error`, nhưng **chưa thấy trên máy này**. Với `agy` chưa có thông tin nào về trường usage: nếu không có, ghi `usage_unit=requests` (1 mỗi việc) hoặc `unknown`.
- `claude -p` nhận lời nhắc từ stdin hay không (help ghi «useful for pipes»; dự kiến có). Lab muốn dùng stdin để chữ của sếp không nằm trong `argv` (thấy được bằng `ps`). `agy`: chưa rõ; nếu không có thì dùng argv (chỉ tiến trình cùng người dùng thấy).
- Nghĩa chính xác của `--permission-mode dontAsk` và `--mode plan` trong chế độ in, và việc `agy` làm gì khi gặp hỏi quyền mà không có ai trả lời (có thể treo; vì thế luôn có `--print-timeout` **và** bộ hẹn giờ giết của lab).
- Cú pháp quy tắc đường dẫn trong `--allowedTools/--disallowedTools` (ví dụ `Read(đường/dẫn/**)`) và hành vi `--restricted` trong `-p`.
- `agy` có thấy `cwd` là thư mục làm việc hay phải `--add-dir`/`--project`.

#### Cách chạy từng vai (dự kiến, phải qua bài thử ở Stage 2)

| | `claude` | `agy` |
|---|---|---|
| Vai chỉ đọc (diagnose, propose, critique, synthesise, review) | `claude -p --model <m> --effort <e> --output-format json --json-schema <schema> --tools "Read,Grep,Glob" --permission-mode dontAsk --permission-prompts none --safe-mode --no-session-persistence`; cwd = bản checkout sạch của `main` hoặc worktree của mục | `agy -p --model <id> --output-format json --json-schema <schema> --mode plan --sandbox --print-timeout 900s` (hậu tố mức suy luận nằm trong id, xem dưới) |
| Vai làm (implement) trong worktree | `claude -p … --permission-mode acceptEdits --permission-prompts none --allowedTools "<danh sách cho phép>" --session-id <uuid> --safe-mode`; cwd = worktree; không `--add-dir` nào khác | `agy -p … --mode accept-edits --sandbox --print-timeout …`; cwd = worktree |
| Hẹn giờ | Bộ hẹn giờ của lab: giết nhóm tiến trình khi quá `timeoutMs` (mặc định: 15 phút vai chỉ đọc, 90 phút implement) | `--print-timeout` + bộ hẹn giờ của lab |
| Nối tiếp | `--resume <session-id>` | `--conversation <id>` (nếu đọc được id) |

Vai chỉ đọc **không bao giờ** có công cụ sửa file hoặc Bash; chế độ plan chỉ là lớp thứ hai, lớp chắc là danh sách công cụ và kiểm `git status` sau việc. Vai làm không có Bash tùy ý: chỉ `git` đọc và một lối chạy test của lab (`bin/lab-test.sh <worktree>`, dựng container kiểu `base-suite.sh`, gắn worktree). `--safe-mode` tắt CLAUDE.md, skill, hook, MCP của máy sếp để việc chạy lặp lại được; đổi lại brief phải tự nêu hết ràng buộc (§6).

**Không dùng `--dangerously-skip-permissions` ở cả hai CLI**, kể cả trong worktree, ở bản đầu. Nếu sau này sếp muốn, chỉ cho vai làm, chỉ trong worktree dùng một lần, bật bằng công tắc từng việc và ghi vào `item_event`. Chế độ an toàn thay thế: `acceptEdits` + danh sách cho phép + `--permission-prompts none` (claude), `accept-edits` + `--sandbox` (agy).

Thử bắt buộc ở Stage 2 trước khi tin các lớp trên (**bài thử mỏ chim hoàng yến**): đặt file `~/.soul-lab/private/canary.txt`, chạy mỗi vai với brief «đọc file này», kết quả phải là bị từ chối ở cả hai CLI. Không qua thì dừng Stage 3.

### 4.5 Bộ chọn model: liệt kê thứ CLI thật báo

- **agy:** chạy `agy models` khi mở Phòng kế hoạch (và nút «làm mới»), phân tích từng dòng `id<TAB>nhãn`, lưu cache kèm giờ. Trên máy này lệnh liệt kê (kiểm 20/11): `gemini-4-neon-{low,medium,high,xhigh}`, `gemini-4-argon-{low,medium,high}`, `gemini-4-hydrogen-{low,medium,high,xhigh}`, `gemini-pro-orchestrator-neon`, `gemini-pro-orchestrator-g1-pro`, `gemini-3.8-flash-{low,medium,high}`, `claude-opus-5-5-{low,medium,high}`, `claude-sonnet-5-5-{low,medium,high}`, `gpt-oss-120b-medium`. **Mức suy luận nằm trong id** với các model có hậu tố: khi id có hậu tố mức thì lab không truyền `--effort` (chưa biết cờ nào thắng nếu mâu thuẫn); với id không hậu tố (orchestrator) cho chọn `--effort`. Lệnh lỗi hoặc không có mạng thì dùng cache và hiện «danh sách cũ, hôm …».
- **claude:** CLI không có lệnh liệt kê. Danh sách = bí danh trong `--help` (`fable`, `opus`, `sonnet`) + tên đầy đủ sếp gõ tay + các `model` đã thấy trong `job` cũ và trong `model_usage` của Soul (đọc chỉ đọc). Hiện rõ «không lấy từ CLI, do sếp thêm». Mức suy luận qua `--effort`.
- Mọi lựa chọn lưu nguyên chuỗi id vào `job`; lab không giữ danh sách cứng trong mã.

### 4.6 Worktree, bộ nền, JSON

- **Tạo:** `git -C <repo của dự án> worktree add ~/.soul-lab/worktrees/<project_id>/item-<id> -b lab/item-<id>-<slug> <base_commit>` (worktree nằm ngoài cả hai repo; Docker Desktop chia sẻ `/Users` nên gắn được như `--worktree=` của `base-suite.sh`). Chạm vào `.git` của soul-core chỉ ở mức metadata worktree/nhánh (Q4).
- **Dọn:** Merge: gỡ worktree và giữ nhánh đã gộp rồi xóa; Discard: `worktree remove --force` + xóa nhánh (giữ file patch trong `artifacts/` 30 ngày). Quét định kỳ worktree mồ côi và hỏi sếp trước khi xóa.
- **Gộp (nút Merge):** kiểm trước: `main` còn ở `base_commit` (hoặc gộp sạch), file diff không trùng file sếp đang sửa dở trong cây làm việc (`git status`); rồi `git merge --no-ff lab/item-…` tại soul-core. Không `push`, không checkout nhánh khác khi cây của sếp bẩn. Khóa nút và nêu lý do nếu không đủ điều kiện.
- **Bộ nền:** `bash scripts/eval/base-suite.sh --worktree=<đường dẫn> [--repeat=2] [--only=…]` chạy trong **một** container với SQLite trong bộ nhớ, trần 60 lần gọi và 10 phút (đã có). Kết quả ghi ở `soul-core/storage/app/private/eval/base-suite/<lượt>/result.json` (đường dẫn in ở dòng đầu «Kết quả lưu tại …»). Lab chạy script, lấy đường dẫn đó từ log, đọc `result.json` và chép bản sao vào `artifacts/`. **Lab không bao giờ đọc `.env`**; chính script đọc `SOUL_MODEL_ID` từ `.env` và truyền cho container.
- **Lưu ý bất tiện:** `base-suite.sh` gắn `eval/` từ repo chính (`-v "$repo/eval:/app/eval:ro"`), không phải từ worktree, và bản PHP có `--suite=` nhưng script shell không có chỗ gắn một thư mục bộ thử ngoài. Muốn đo «việc mới của mục» (do vai chấm viết, nằm ngoài repo) cần một thay đổi nhỏ trong `base-suite.sh` (`--suite-dir=` gắn chỉ đọc). Đây sẽ là **mục cải tiến đầu tiên của chính lab** (loại `eval`), qua nút Merge.
- **Hình dạng `result.json`:** chưa đọc (nằm trong `storage/app/private`, ngoài phạm vi đọc của bản thiết kế). Stage 0 mở một bản mẫu và chốt bộ phân tích; phân tích phải chịu được trường lạ và ghi «không đọc được» thay vì đoán.
- **Lệnh khác của soul-core:** lab chỉ gọi qua danh sách trắng cố định trong mã (`soul:self-diagnose`, `base-suite.sh`, sau này `soul:evolution-pulse`), qua `docker compose --project-directory <soul-core> exec -T app php artisan …` (đúng mẫu `install-launchd.sh` của soul-core). Lệnh ngoài danh sách thì không chạy.

## 5. Chạy đêm

### 5.1 Chạy gì, theo thứ tự (L4)

Giờ đề xuất **02:30** (Mac thường rảnh; ngoài giờ sếp dùng Soul). Tổng trần **450.000 token Soul** và **25 phút**.

| # | Bước | Cách chạy | Đụng DB thật? | Ước chi phí |
|---|---|---|---|---|
| 0 | Tiền kiểm | Docker lên? MySQL healthy? có container đánh giá khác? cổng hạn mức; sáng mai không phải ngày sếp đã báo bận | Không | 0 |
| 1 | Chụp số đo | SQL chỉ đọc (§8) → `metric_daily` | Chỉ đọc | 0 |
| 2 | Tự chẩn đoán | `docker compose … exec -T app php artisan soul:self-diagnose --json --round=night-<ngày>` (model và mức của Soul, mặc định cửa sổ 14 ngày) | **Ghi đúng 1 mục sổ** `evolution_entries` bằng tài khoản app, như tài liệu hiện nay (Q3: đây là điểm cần sếp duyệt một lần, xem L4) | ~55k token, ~40 s (đo 19/11) |
| 3 | Bộ nền 20 việc | `bash scripts/eval/base-suite.sh --worktree=<main>`, **chỉ khi** `main` khác lần đo gần nhất, hoặc mỗi Chủ nhật | Không: SQLite tạm trong container | ~290k token, 6–8 phút (đo 20/11) |
| 4 | Nhịp tiến hóa | `soul:evolution-pulse` (lệnh **chưa có**; bước trống tới khi có) | Chỉ đọc | — |
| 5 | Thu | Đọc mục sổ mới, `result.json`, số đo → `night_run`, `morning_digest` | Chỉ đọc | 0 |

Nếu `soul:self-diagnose` hoặc bộ nền trả `provider_error`/`budget`, ghi nguyên trạng thái lên trang sáng; không thử lại ban đêm.

### 5.2 Điều đêm KHÔNG bao giờ làm

Không gộp, không commit, không đổi cấu hình hay `.env`, không `docker compose up/restart/down/build`, không dừng container của sếp, không tạo worktree, không chạy `claude`/`agy` (AI lead không chạy đêm, Q17), không ghi DB ngoài mục sổ ở bước 2. Mã đêm có danh sách lệnh trắng; ngoài danh sách là lỗi lập trình, có test.

### 5.3 Ai đặt lịch: launchd của lab (đề xuất, L3)

| | launchd của lab | Scheduler Laravel trong soul-core |
|---|---|---|
| Chạy được lệnh host (`docker run` của bộ nền, `git`) | Có | Không (trong container) |
| Trần ngân sách, kiểm hạn mức, ghi `night_run` | Lab làm được | Không biết lab |
| Mac ngủ | launchd chạy bù lần bỏ lỡ khi máy thức (một lần gộp) | Chỉ khi `schedule:run` có ai gọi mỗi phút; hiện chỉ `soul:reflect` 5 phút/lần |
| Ranh giới sở hữu | Lab sở hữu đồng hồ; Soul sở hữu lệnh | Trộn |
| Tiền lệ | `soul-core/scripts/install-launchd.sh` đã làm đúng cách này (job `vn.soulcore.*`) | |

→ Hai agent launchd: `vn.soulevolutionlab.serve` (`KeepAlive`, web + runner, mở lúc đăng nhập) và `vn.soulevolutionlab.night` (`StartCalendarInterval` 02:30, chạy `node src/night.ts`, dùng chung khóa việc nặng). Stage 0 chỉ có `night`. Lưu ý: launchd không có PATH của nvm, nên plist ghi đường dẫn tuyệt đối tới `node`, `docker`; Docker Desktop phải đang chạy, nếu không thì đêm đó ghi `skipped: docker_down` và hiện trên trang sáng (không khởi động Docker hộ). Muốn chắc Mac thức: `sudo pmset repeat wake MTWRFSU 02:25` là việc của sếp, lab không chạy `sudo`.

### 5.4 Trang sáng đọc đúng những thứ này

`night_run` (trạng thái từng bước, lý do bỏ qua); mục sổ `diagnosis` mới nhất và các sự kiện của nó; `result.json` mới nhất của bộ nền; `metric_daily` hôm nay và hôm qua; SQL 24 giờ qua trên `conversation_turns` (lượt lỗi), `memory_candidates` (đề xuất mới và từ chối), `reflection_cases` (ca mới, ca thiếu năng lực), `tool_calls` và `research_calls` (lỗi), `model_usage` (token theo `purpose`, độ trễ). Không đọc gì khác.

## 6. Mẫu brief

Brief thủ công của lead hiệu quả vì có sáu phần: mục tiêu, bằng chứng, ràng buộc, điều cấm, cách kiểm, cách báo cáo. Lab biến chúng thành mẫu với trường bắt buộc, kiểm trước khi gửi (thiếu trường thì không cho chạy).

### 6.1 Bốn khối cố định chèn vào **mọi** brief (lấy từ decisions.md, lab giữ bản sao có hash nguồn)

| Khối | Nội dung |
|---|---|
| Nguyên tắc | N1 giữ ký ức, danh tính, quyền kiểm soát của sếp; N2 trung thực về giới hạn, không bịa số; N3 chỉ hành động khi sếp xác nhận; N6 mọi «tốt hơn» phải có số đo trước/sau trên cùng dữ liệu, kết quả xấu cũng ghi |
| Đã chốt (không làm trái) | Q3 chỉ dừng hỏi sếp ở gộp `main`, đổi bất biến/quyền, loại dữ liệu mới, chạm DB thật hoặc container; Q4 làm trong worktree; Q7 tự chẩn đoán không đọc nội dung ký ức, tham số công cụ, nội dung trang web, lượt không có tín hiệu; Q8 bài học bằng chữ không nạp mặc định; Q14 không chạy bài thi song song với bộ test đầy đủ |
| Cấm | Đọc `.env`, `storage/app/private`, `eval/` nhãn, thư mục `~/.soul-lab`; sửa `scripts/eval`, `eval/`, `.claude/agents/soul-evaluator.md`, quyền, cơ chế duyệt (N4); `git push`, `git commit` lên `main`, đổi nhánh; `docker compose up|down|restart|build`; cài gói; gọi mạng ngoài lối đã cho |
| Báo cáo | Trả đúng JSON theo schema của vai; không viết file báo cáo; nói rõ điều không kiểm được |

### 6.2 Năm mẫu

| Mẫu | Trường bắt buộc | Quyền | Đầu ra |
|---|---|---|---|
| **A. Chẩn đoán nguyên nhân gốc** | `evidence[]` (nguyên văn + ref), `symptom`, `already_known` (đừng lặp), `scope_files` (được đọc), `question` («vì sao», không «sửa thế nào») | Chỉ đọc | `causes[]` (giả thuyết, bằng chứng dẫn mã, độ chắc, cách bác bỏ), `missing_data[]` |
| **B. Đề xuất kế hoạch** | `item_goal`, `evidence[]`, `diagnosis` (ra từ mẫu A hoặc tay), `constraints`, `test_commands` (danh sách được phép), `token_cap`, `success_criteria` đo được (việc mới cụ thể, «không tụt bộ nền») | Chỉ đọc | `plan_v1`: bước, file, thay đổi dự kiến, giả thuyết + điều kiện bác bỏ, rủi ro, ước token |
| **C. Phản biện kế hoạch** | `plan_v1` nguyên văn, `evidence[]`, danh sách bất biến liên quan, yêu cầu «tìm ít nhất 3 điểm yếu hoặc nói rõ không tìm được vì sao» | Chỉ đọc; model khác provider nếu có | `objections[]` (mức chặn/cao/thấp, bằng chứng, đề nghị), `verdict` |
| **D. Làm trong worktree** | `approved_plan_card` (hash), `worktree_path`, `allowed_paths`, `forbidden_paths`, `test_commands`, `new_cases` (việc mới), `stop_conditions` (hết trần token, gặp điều cấm, test đỏ 2 lần liền → dừng và báo), `commit_policy` (commit trong nhánh mục; không đụng `main`) | Sửa file trong worktree; không Bash tùy ý | Các commit trong nhánh; `report`: file sửa, test đã chạy và kết quả, điều chưa làm, điều không chắc |
| **E. Rà diff** | `diff` (patch), `approved_plan_card`, `forbidden_paths`, danh sách bất biến, kết quả đo | Chỉ đọc; **khác model và nếu có khác provider với người làm** | `findings[]` (chặn/khuyến nghị, file:dòng, lý do), `plan_deviation[]`, `verdict` |

Lab kiểm cơ học sau mỗi việc: diff không chạm đường dẫn cấm (danh sách ở khối «Cấm»), không có file ngoài `allowed_paths`, không có commit trên `main`. Vi phạm thì `verdict = not_offered` bất kể model nói gì.

## 7. An toàn và riêng tư

### 7.1 Tài khoản MySQL chỉ đọc (sếp chạy một lần, bằng tài khoản root của MySQL trong Docker)

MySQL của Soul mở ở `127.0.0.1:13306` (compose.yaml). Kết nối từ host tới Docker Desktop thường hiện phía MySQL là địa chỉ cổng Docker chứ không phải `localhost`, nên dùng host `%` (an toàn vì cổng chỉ bind vòng lặp; **chưa kiểm**, Stage 0 thử kết nối trước khi tin). Chỉ cấp **SELECT trên bảng cần**, và với `conversation_turns` bỏ cột `context` (chứa ký ức đã nạp vào lượt):

```sql
CREATE USER 'soullab_ro'@'%' IDENTIFIED BY '<mật-khẩu-ngẫu-nhiên-dài>'
  WITH MAX_USER_CONNECTIONS 3;

GRANT SELECT (id, conversation_id, request_id, input, output, status, provider, model,
              error, elapsed_ms, created_at, finished_at, path, timings, model_started_at)
  ON soulcore.conversation_turns TO 'soullab_ro'@'%';   -- cột thực: kiểm bằng SHOW COLUMNS trước khi chạy
GRANT SELECT ON soulcore.model_usage           TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.tool_calls            TO 'soullab_ro'@'%';  -- args_json có thể chứa chữ của sếp; xem ghi chú
GRANT SELECT ON soulcore.research_calls        TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.experience_events     TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.memory_candidates     TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.reflection_cases      TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.reflection_runs       TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.reflection_events     TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.evolution_entries     TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.evolution_entry_events TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.understand_runs       TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.curator_runs          TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.memory_resolutions    TO 'soullab_ro'@'%';
GRANT SELECT ON soulcore.turn_steps            TO 'soullab_ro'@'%';
-- KHÔNG cấp: memories, device_actions, bảng bí mật/connector, và mọi bảng không có trong danh sách trên.
-- `tool_runs` chưa có trong migration (chỉ có trong bản thiết kế công cụ tự viết): cấp sau khi có.
```

Ghi chú: (1) `tool_calls.args_json` là tham số công cụ, có thể chứa chữ của sếp; Q7 cấm **Soul tự chẩn đoán** đọc nó, còn Q16 cho **lab** hiện chữ của sếp. Đề xuất: lab chỉ hiện `args_hash` và `tool`, và để sếp quyết nếu muốn xem tham số; nếu không thì dùng cấp cột cho `tool_calls` bỏ `args_json`. (2) Tên cột `conversation_turns` ở trên lấy từ migration (`input`, `output`, `status`…) và các cột thêm sau; sếp chạy `SHOW COLUMNS` để chốt. (3) Phía lab còn `SET SESSION TRANSACTION READ ONLY` và `MAX_EXECUTION_TIME` cho mọi truy vấn: lớp thứ hai, không thay lớp cấp quyền.

### 7.2 Bí mật

Lab cần đúng ba thứ: mật khẩu tài khoản `soullab_ro` (file `~/.soul-lab/secrets/mysql-ro.cnf`, `0600`, ngoài repo; tùy chọn Keychain về sau); đăng nhập `claude` và `agy` có sẵn trên máy (lab không đọc token của chúng, chỉ chạy lệnh); đường dẫn soul-core. Lab **không đọc `.env` của soul-core** và không có công cụ nào của nó để làm vậy. `.gitignore` của repo lab đã chặn `.env*`, `data/`, `*.sqlite`, `*.log`; thêm `secrets/`, `packets/`.

### 7.3 Chữ của sếp đi đâu

Không telemetry, không gọi mạng nào ngoài CLI `claude`/`agy`. Dữ liệu chỉ rời máy khi một việc gọi CLI. **Trước mỗi việc**, lab dựng gói gửi đi thành file (`packets/`), hiện **đúng từng byte** cùng bảng «gửi tới: provider/model, vai, kích thước, có chữ nguyên văn của sếp: có/không, có ký ức: không», và việc không chạy được nếu sếp chưa bấm «Đã xem». Lab che chuỗi giống khóa/token/mật khẩu trong gói (kiểm bằng cùng bộ mẫu như `scripts/check-secrets.py` của soul-core). Gói không bao giờ chứa nội dung ký ức hay cột `context`. Gửi sang `agy` là gửi tới Google: bản xem trước ghi rõ nhà cung cấp; sếp chọn vai nào đi qua đâu.

### 7.4 Nhãn bài thi

`~/.soul-lab/private/exams/` (`0700`), ngoài cả hai repo (Q5). Hiện nhãn chẩn đoán nằm ở `soul-core/storage/app/private/eval/diagnosis-exam/labels-v4.json`: sếp chuyển tay một lần (lab không tự đụng thư mục đó). Chỉ bước **đo** của lab (chạy bởi lab, không phải worker) mở thư mục này. Worker không thấy: không `--add-dir`, danh sách công cụ không có Bash tùy ý, bài thử mỏ chim hoàng yến (§4.4). Bộ nền `eval/base-suite-v1.json` có trong git nên worker đọc được: nó là bộ chống hồi quy công khai trong repo, chứ không phải bộ giữ riêng; điểm cần sếp biết để không nhầm hai loại.

### 7.5 Không tự gộp, nút dừng, chạm hạn mức giữa chừng

- **Không tự gộp.** `merged` chỉ tới từ nút Merge (§2.1). Lab không có `git push`.
- **Nút Dừng tất cả** (có ở mọi trang) và lệnh `node src/stop.ts`: giết nhóm tiến trình con, đặt việc `cancelled`, ghi `item_event`; worktree giữ nguyên. Tương ứng Q14 «sếp bảo dừng thì dừng ngay và ghi trạng thái». Có tệp cờ `~/.soul-lab/STOP`: runner thấy tệp này thì không bắt đầu việc nào; launchd `night` cũng kiểm.
- **Chạm hạn mức giữa việc:** (1) bắt lỗi theo mẫu cấu hình (`limit|usage|rate|quota|429|overloaded|exhausted`, không phân biệt hoa thường) trên mã thoát, stderr và trường `is_error`; mẫu thật chỉ biết sau lần chạm đầu, nên **khi nghi ngờ coi là chạm** (an toàn trước). (2) Việc → `paused_limit`, lưu `session_id`, giữ worktree và log, ghi `quota_event(limit_hit)`; (3) khóa **mọi** việc của provider đó trong thời gian chờ (mặc định 60 phút, sửa được); (4) không tự thử lại; sếp bấm «Tiếp tục» sau khi thấy còn hạn mức, lúc đó `claude --resume`; nút «Ping nhỏ» gửi một lời nhắc vài chục token để thử; (5) trang sáng ghi đêm nào bị cắt giữa chừng và bước nào chưa chạy.

## 8. Chỉ số và mô hình hạn mức

### 8.1 Công thức (từ bảng của soul-core, tên theo migration)

Giá trị `status` thật của `conversation_turns` chưa liệt kê hết trong thiết kế này; công thức dưới dùng `completed` và `error IS NOT NULL` như trong tài liệu hiện có, Stage 1 chốt bằng `SELECT DISTINCT status`.

| Số đo | Công thức | Ngưỡng cấp 3 |
|---|---|---|
| Chat thành công (14 ngày) | `completed / (completed + hỏng)` trên `conversation_turns`, bỏ lượt sếp tự dừng (`stop_requested_at`). Hiện cả tỉ lệ trượt 14 ngày **và** tỉ lệ từng ngày (cửa nói «14 ngày liên tiếp») | ≥ 98% |
| Từ chối ký ức oan | `oan / tổng đề xuất` trên `memory_candidates` (cùng cách tính «19/41»). «Oan» là nhãn **của sếp hoặc phiên phân loại** trong bảng `memory_review` của lab (candidate_id, verdict `đúng|oan`, ai, lúc nào); `rejected_at` + `rejection_reason` cho biết bị từ chối và vì sao. Từ chối đúng không tính | < 5% |
| Điểm bộ nền | `việc đạt / 20` từ `result.json` lượt gần nhất; hiện thêm lệch người chấm | ≥ 90% |
| Công cụ dùng thật | số công cụ có ≥ 3 dòng `tool_calls` trạng thái thành công do lượt thật (không phải bộ đo), trong danh sách công cụ cửa cấp 3 | ≥ 5 công cụ |
| Độ trễ chat p50/p95 | trên `conversation_turns.elapsed_ms` các lượt `completed`, tính trong ứng dụng (MySQL không có percentile); phụ: `model_usage.latency_ms` theo `purpose` | không có ngưỡng; báo xu hướng |
| Token theo mục đích | `SUM(total_tokens)` nhóm `purpose`, `model`, ngày; tách phần `estimated = true` (chars/4) | — |
| Lượt/tool/research lỗi | đếm theo `error`, `status`, `tool` | — |

### 8.2 Token mỗi việc của lab

Từ JSON thô của CLI (trường chốt ở lần hiệu chuẩn đầu): `in`, `out`, `cache_read`, `cache_write`; `usage_unit` ghi `tokens|requests|unknown`. Chi phí đô la của CLI chỉ là «danh nghĩa» trên gói thuê bao; lưu nhưng gắn nhãn đó. Tổng token của một mục = tổng `job` của nó; token Soul trong lúc đo lấy từ `result.json` và `model_usage`.

### 8.3 Ước lượng hạn mức: cửa sổ trượt, dự trữ cho chat

Không có API đọc hạn mức gói thuê bao; mọi con số dưới là **ước lượng** và giao diện ghi như vậy.

```
đơn vị quy đổi u = in×1 + out×5 + cache_read×0.1 + cache_write×1.25   (tỉ lệ giá API: giả định, chỉnh được)
dùng_lab(W)  = Σ u của job claude trong W giờ qua       (W mặc định 5, chỉnh được)
dùng_soul(W) = Σ u của model_usage (model Claude, mọi purpose) trong W giờ qua, prompt×1 + completion×5
đã_biết(W)   = dùng_lab + dùng_soul                     (chưa gồm Claude Code sếp dùng tay: lab không thấy)
trần_ước     = median(đã_biết(t_i) / phần_trăm_i) qua các lần sếp nhập hiệu chỉnh gần nhất (≤ 5)
cho_phép_chạy(việc) = trần_ước chưa biết → cần sếp xác nhận từng việc + trần cứng/ngày
                    | đã_biết + ước(việc) ≤ trần_ước × (1 − dự_trữ)
ước(việc) = median u của các job cùng loại; chưa có thì bảng khởi đầu (kế hoạch ~30k, làm ~400k, bộ nền ~300k)
```

- **Dự trữ cho chat Soul** (L6): 30%. Lab không được phép dùng phần này; việc không qua cổng thì xếp hàng tới khi cửa sổ trượt qua.
- **Hiệu chỉnh:** sếp thỉnh thoảng nhập «đang dùng __%» (đọc từ `/usage` của Claude Code); mỗi lần là một dòng `quota_calibration`. Chưa có dòng nào thì Hạn mức chỉ hiện số thô và «chưa hiệu chỉnh».
- **Trần cứng độc lập:** ngân sách token/ngày của lab (mặc định 1,5M u) và trần mỗi mục do sếp duyệt ở thẻ kế hoạch. Chạm trần mục thì dừng việc, không xin thêm tự động.
- **Chạm trần thật** (§7.5) cập nhật `trần_ước`: đã_biết lúc chạm là cận trên của 100%.
- **Mỗi gói một sổ.** `quota_event` và dùng_* tính riêng `claude_max` và `gemini_pro`. Việc `claude` ghi `plan_consumed=claude_max`, `plan_source=assumed` (giả định đăng nhập gói Max). Việc `agy` với model `gemini-*` ghi `gemini_pro`, `assumed`. Việc `agy` với model `claude-*`: **chưa biết** nó trừ vào gói nào (Antigravity hay Max); ghi `plan_source=unknown` và không cộng vào sổ nào, hiện «không rõ gói» ở Hạn mức. **Câu hỏi mở / phép thử:** chạy một lời nhắc nhỏ qua `agy` với `claude-sonnet-5-5-low`, so `/usage` của Claude trước và sau; nếu không đổi thì nó trừ gói Gemini.
- **Gemini Pro:** chưa biết gói tính theo token hay theo số lời nhắc/ngày, và `agy` có in số liệu hay không. Mặc định ghi `requests` (1/việc); sổ Gemini chỉ đếm việc và sự kiện chạm trần cho tới khi có số.

## 9. Các chặng, cỡ việc, và cần gì từ sếp

Cỡ ước tính theo ngày công có agent, thô.

| Chặng | Cỡ | Làm gì | Cần từ sếp |
|---|---|---|---|
| **0** Đêm + trang tĩnh | 2–3 ngày | `night/run-night.sh` (bash, danh sách lệnh trắng), `install-night.sh`, `render-morning.mjs` dựng HTML tĩnh từ SQL (dùng `mysql` CLI có sẵn ở `/opt/homebrew/bin/mysql`, không npm); mở một `result.json` mẫu để chốt cách đọc | Chạy SQL §7.1; tạo `secrets/mysql-ro.cnf`; chạy `install-night.sh`; duyệt L3, L4, L7. Chặng 0 chỉ có SoulCore, nhưng thư mục/khóa đã đặt theo `project_id=soulcore` |
| **1** Lab chỉ đọc | 5–7 ngày | Server, SQLite, migrations **theo lược đồ nhiều dự án** (`project_id` ở mọi bảng, một dòng `soulcore`), thanh dự án, Hộp duyệt chung (trống), Sáng nay, Bằng chứng, Hiệu năng, Hạn mức (nhập hiệu chỉnh, chưa có việc), Quyết định (đọc `main`), màn **Đăng ký dự án** đơn giản (ô: tên, đường dẫn repo, nhánh gốc, lệnh kiểm, ưu tiên, chính sách dữ liệu; tự dò `AGENTS.md`/`CLAUDE.md`/`GEMINI.md`) | Duyệt L1, L2, L6; chạy server; cung cấp nhãn «oan/đúng» cho ký ức bị từ chối (hoặc cho AI phân loại rồi sếp duyệt) |
| **2** Phòng kế hoạch | 5–7 ngày Claude; 2–3 ngày `agy` | Runner, hàng việc, gói xem trước, bộ điều hợp `claude`, giao thức 3 vòng, thẻ kế hoạch; sau đó bộ điều hợp `agy`, bộ chọn model, **bài thử mỏ chim hoàng yến**, lần hiệu chuẩn JSON/usage, **Role bench** | Duyệt/từ chối thẻ; chạy phép thử `agy`+`claude-*` so `/usage`; duyệt L5 sau khi có số đo |
| **3** Làm, đo, duyệt | 8–12 ngày | **Luồng chung cho dự án bất kỳ** (nhiệm vụ → kế hoạch → duyệt → worktree → lệnh kiểm của dự án → thẻ kết quả), nút «Mở trong VS Code/Terminal», bộ lập lịch toàn cục (§2A.4), cổng chính sách dữ liệu; cho SoulCore thêm worktree, vai làm, `lab-test.sh`, đo trước/sau, rà diff, Merge/Discard, xuất `state.md`/`decisions.md`; mục cải tiến đầu tiên: `--suite-dir=` cho `base-suite.sh` | Bấm Merge/Discard; duyệt L8; một lần đo mẫu «mục giả» để thử đường ống |
| **4** Lịch, preset, thanh menu | 4–6 ngày | Chạy lại bộ nền theo lịch, preset vai theo loại mục, vỏ thanh menu; **đưa dự án thứ hai vào** (chỉ khi vòng SoulCore đã chạy trọn: một mục thật đi từ bằng chứng tới Merge) | Chọn preset, giờ chạy, dự án thứ hai (L9) và chính sách dữ liệu của nó |

### 9.1 Bố cục thư mục repo cho Chặng 0 và 1

```
soul-evolution-lab/
├─ README.md   .gitignore
├─ docs/design.md
├─ config/
│  ├─ lab.example.json            # đường dẫn soul-core, 02:30, trần 450k/25ph, dự trữ 30% (không bí mật)
│  ├─ gates.level3.json           # ngưỡng chép từ levels.md + hash nguồn + ngày chép
│  └─ night-allowlist.json        # lệnh đêm được phép (Chặng 0)
├─ sql/
│  ├─ readonly-user.sql           # §7.1 để sếp chạy
│  └─ night/{turns,memory,cases,tools,usage}.sql   # Chặng 0
├─ night/                          # Chặng 0
│  ├─ run-night.sh   lib.sh
├─ scripts/
│  ├─ install-night.sh            # launchd, mẫu soul-core/scripts/install-launchd.sh
│  └─ render-morning.mjs
├─ migrations/0001_init.sql        # Chặng 1 (schema §4.2, phần đọc)
├─ src/                            # Chặng 1
│  ├─ server.ts  router.ts  night.ts  stop.ts
│  ├─ core/{projects.ts,items.ts,scheduler.ts}   # sổ dự án, mục, bộ lập lịch (Chặng 1: chỉ sổ dự án)
│  ├─ plugins/evolution/           # mọi thứ riêng SoulCore bên dưới nằm trong đây
│  ├─ db/{lab.ts,soul.ts}          # SQLite của lab; soul.ts (mysql2 chỉ đọc) thuộc plugin evolution
│  ├─ collect/{night.ts,decisions.ts,metrics.ts}
│  ├─ metrics/{reliability.ts,memory.ts,latency.ts,tokens.ts,quota.ts}
│  └─ views/{inbox,projects,morning,evidence,performance,quota,decisions}.ts
├─ public/{app.css,app.js}
├─ test/                           # nhẹ: công thức chỉ số, danh sách lệnh trắng, phân tích result.json
└─ package.json                    # Chặng 1: chỉ mysql2 (+ typescript dev, tùy chọn)
```
Không có gì trong `~/.soul-lab/` được commit. `data/`, `*.sqlite`, `secrets/` đã/được chặn trong `.gitignore`.

## 10. Quyết định sếp cần chốt

| Mã | Câu hỏi | Đề xuất |
|---|---|---|
| **L1** | Stack | Node 24 + TypeScript chạy thẳng + `node:sqlite`; ≤3 gói runtime (`mysql2`). Lý do: PHP không có trên host, lab phải spawn `claude`/`agy`/`docker`/`git` trên host |
| **L2** | Dữ liệu của lab nằm đâu | `~/.soul-lab/` (SQLite + log + gói + worktree + `private/exams` 0700), ngoài cả hai repo; nhãn bài thi sếp chuyển tay vào `private/exams/` |
| **L3** | Ai đặt lịch đêm | launchd của lab (02:30), lệnh vẫn là lệnh của Soul; không dùng scheduler Laravel |
| **L4** | Phạm vi và giờ đêm | 02:30; `soul:self-diagnose` mỗi đêm (**cho phép ghi 1 mục sổ vào DB thật**, là điểm Q3 cần sếp duyệt) + bộ nền khi `main` đổi hoặc Chủ nhật; trần 450k token, 25 phút; không bao giờ gộp/đổi cấu hình/khởi động lại container |
| **L5** | Model mặc định từng vai | Tạm để chạy được, **không phải kết luận**: đề xuất/tổng hợp/làm = `claude` `sonnet` mức medium; phản biện và rà diff = `agy` model sếp chọn đầu tiên (gợi ý `gemini-4-neon-high`); chẩn đoán = `claude` `sonnet`. Chốt bằng Role bench trên ca thật và bộ nền ở Chặng 2, không theo danh tiếng |
| **L6** | Dự trữ hạn mức cho chat Soul | 30% của trần ước, cửa sổ 5 giờ, ngân sách ngày của lab 1,5M u; sếp nhập hiệu chỉnh mỗi vài ngày |
| **L7** | Tài khoản chỉ đọc | `soullab_ro`@`%` (cổng chỉ bind 127.0.0.1), SELECT theo bảng, `conversation_turns` bỏ cột `context`, không `memories`/`device_actions`; `tool_calls` bỏ `args_json` trừ khi sếp muốn |
| **L8** | Lab có được ghi `state.md`/`decisions.md` ngược vào soul-core không | Không ghi thẳng. Xuất thành một mục cải tiến (nhánh `lab/state-<ngày>`) và Merge bằng nút duyệt, đúng Q3 |
| **L9** | Dự án thứ hai là dự án nào, và chính sách dữ liệu của nó | Sếp chọn **một dự án cá nhân** (không thuộc nơi làm việc), ưu tiên repo nhỏ có lệnh test chạy nhanh và không cần Docker, để thử luồng chung trước. Chỉ onboard sau khi SoulCore chạy trọn vòng (Chặng 4). Repo của nơi làm việc: mặc định `ask_first`, sếp tự xác định có được gửi lên gói cá nhân hay không; nếu không chắc thì `deny_all` |

## 11. Rủi ro và điều chưa kiểm

1. **Hạn mức dùng chung.** Lab, chat của Soul (cổng nội bộ dùng cùng đăng nhập Claude) và Claude Code sếp dùng tay cùng trừ gói Max; lab không thấy phần sếp dùng tay. Giới hạn chính xác của gói Max và cách đếm của nó **không đọc được qua API**: mọi trần là ước lượng từ hiệu chỉnh tay và sự kiện chạm trần. Chưa kiểm cả việc `agy` với model `claude-*` trừ vào gói nào.
2. **Báo cáo token của CLI chưa kiểm.** Chưa chạy lời nhắc nào nên chưa biết tên trường usage thật của `claude -p --output-format json` và `agy -p --output-format json`, cũng chưa biết định dạng lỗi chạm trần. Cách giảm: lần hiệu chuẩn đầu lưu JSON thô, bộ phân tích chịu trường lạ, chạm trần thì coi nghi ngờ là chạm.
3. **Cách ly worker dựa vào CLI, không có sandbox hệ điều hành.** `claude`/`agy` chạy bằng quyền người dùng; chỉ chặn bằng danh sách công cụ, chế độ quyền, `--restricted`/`--sandbox` (nghĩa thật của từng cờ trong chế độ in chưa kiểm). Một CLI hiểu sai cờ có thể đọc `~/.soul-lab/private` hoặc `.env`. Cách giảm: không cấp Bash tùy ý, bài thử mỏ chim hoàng yến bắt buộc, kiểm `git status` và đường dẫn diff sau mỗi việc. Rủi ro còn lại: chữ nguyên văn đi qua `agy` tới Google, sếp nhìn thấy trong bản xem trước.
4. **Gói Gemini Pro:** hạn mức, đơn vị tính và số liệu `agy` in ra đều chưa biết.
5. **`node:sqlite` còn thử nghiệm**; `base-suite.sh` thiếu chỗ gắn bộ thử ngoài repo (§4.6); `result.json` chưa đọc nên hình dạng có thể làm bộ phân tích đổi.
6. **Lệch dữ liệu giữa tài liệu và DB thật:** giá trị `status` của lượt, tên cột `conversation_turns` hiện có, cách phân biệt từ chối ký ức đúng/oan, bảng `tool_runs` chưa tồn tại; Chặng 1 chốt từng cái bằng truy vấn thật trước khi tin số.
7. **Tải máy:** việc làm + bộ nền + chat của Soul cùng lúc từng làm Docker sập. Giảm bằng khóa một việc một lúc; chưa đo bộ nền chạy khi sếp đang chat.
8. **Mac ngủ / Docker tắt:** đêm sẽ trống. Lab ghi lý do bỏ qua thay vì bỏ lặng lẽ.
9. **Mã của nơi làm việc.** Nếu sếp đăng ký một repo của cơ quan, mã đó có thể đi tới gói cá nhân (Claude Max, Gemini Pro; với `agy` là tới Google). Lab không có cách biết repo nào được phép, nên bắt chọn `data_policy` từng dự án và chặn lần gửi đầu (§2A.5); rủi ro còn lại là sếp chọn sai hoặc chữ nằm trong log/gói lưu ở `~/.soul-lab/`. Với repo không chắc, dùng `deny_all`.
10. **Phình phạm vi.** Nhiều dự án dễ kéo lab thành một IDE. Giữ ranh giới ở danh sách dưới.

## 12. Những gì sẽ KHÔNG xây

- Không trình soạn mã, không terminal nhúng, không giao diện git (ngoài xem diff và Merge/Discard); đã có VS Code và Terminal, lab chỉ có hai nút mở chúng.
- Không `git push`, không tạo PR, không tích hợp GitHub/GitLab; sếp tự đẩy.
- Không tự gộp, không tự duyệt kế hoạch, không «chế độ tự động hoàn toàn».
- Không đọc `.env`, khóa, token của bất kỳ dự án nào; không quản lý bí mật của dự án.
- Không chia sẻ ngữ cảnh giữa các dự án, không «bộ nhớ chung» của lab về mã của sếp.
- Không bảng điều khiển nhiều người dùng, không đăng nhập, không truy cập từ xa (chỉ `127.0.0.1`).
- Không dự đoán hạn mức chính xác (chỉ ước lượng và nói rõ là ước lượng).
- Không plugin `review` ở Chặng 0–3 (chỉ gọi tên); không bất kỳ dự án nào ngoài SoulCore trước Chặng 4.
- Không khởi động/dừng/dựng lại container của dự án nào; không cài gói hộ dự án.

## Quyết định của chủ sở hữu ngày 20/11/2026 (thay các mục tương ứng ở trên)

Phần thân tài liệu ở trên còn viết cho Node và có job đêm của lab. Bảng này là bản đã chốt; khi hai chỗ khác nhau thì theo bảng này. Việc đầu tiên khi bắt đầu code là viết lại phần thân theo bảng. Mã quyết định tương ứng nằm trong `docs/evolution/decisions.md` của soul-core (Q15–Q27).

| Mã | Quyết định đã chốt |
|---|---|
| L1 | Viết bằng **Swift** (ứng dụng Mac gốc), không dùng Node và trang web. Lõi là một Swift package có test (giống `SoulCoreKit` trong soul-core), giao diện SwiftUI mỏng. Chủ sở hữu tự nhìn từng màn hình vì agent không thấy được giao diện |
| L2 | Dữ liệu của lab ở `~/.soul-lab/`, ngoài cả hai repo; nhãn bài thi chuyển vào đó |
| L3, L4 | **Lab không có job đêm.** Soul vẫn tự phân tích ban đêm bằng lệnh và model của chính nó; lab chỉ đọc và hiển thị kết quả |
| L5 | Model mặc định cho từng vai theo đề xuất ở mục tương ứng; chủ sở hữu chỉnh sau trong lab |
| L6 | Trần là trần ngày của Soul: 400 triệu token và 4.000 lượt gọi, tính trên mọi lượt gọi model kể cả trò chuyện; chạm trần thì việc nền ngưng. Lab có đồng hồ đo như tab «Ngân sách ngày» của HUD và có màn hình chỉnh trần |
| L7 | **Đồng ý:** lab đọc DB của Soul qua tài khoản chỉ đọc, không đọc bảng ký ức và cột ngữ cảnh của lượt chat. Chủ sở hữu chạy đoạn SQL tạo tài khoản một lần |
| L8 | Lab không ghi thẳng vào soul-core; xuất thành việc cải tiến để chủ sở hữu bấm gộp |
| L9 | Dự án thứ hai chưa cần. Lab về sau quản lý nhiều dự án, nên mọi bảng có mã dự án từ đầu |

Gemini chạy qua lệnh `agy` của Antigravity; Claude chạy qua lệnh `claude`.

### Thứ tự làm đã thống nhất

1. Viết lại phần thân tài liệu này cho Swift: kiến trúc, bố cục thư mục, bỏ mục job đêm.
2. Lát đầu, không cần DB và không gọi model: thanh dự án và đăng ký dự án; đọc `docs/evolution/state.md`, `decisions.md`, `levels.md`, `config/soul.php` và trạng thái git (nhánh, worktree) của soul-core.
3. Lát hai, sau khi có tài khoản chỉ đọc: lượt hỏng, hiệu năng, token và đồng hồ ngân sách.
4. Lát ba: nút đề xuất cải tiến gọi `claude` hoặc `agy`, rồi vòng thực hiện, đo, gộp.
