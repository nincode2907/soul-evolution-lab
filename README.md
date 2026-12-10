# My Lab (Soul Evolution Lab)

Ứng dụng macOS gốc viết bằng **Swift / SwiftUI** làm trạm điều hành vòng tiến hóa cho SoulCore (và về sau nhiều dự án): xem trạng thái & git, đọc bằng chứng từ DB chỉ đọc, theo dõi ngân sách ngày, lập kế hoạch cải tiến với `claude` / `codex` / `agy` (bật tắt từng nhà cung cấp trong Cài đặt), chạy trong worktree cô lập, đo kiểm và duyệt Merge/Discard.

Thiết kế chi tiết: [docs/design.md](docs/design.md).

## Nguyên tắc

- Tách hẳn khỏi `soul-core`. Dữ liệu riêng của lab nằm tại `~/.soul-lab/` (ngoài cả hai repo).
- Không lưu bí mật, token hay nội dung hội thoại trong repo này.
- Lab chỉ đọc DB SoulCore qua tài khoản chỉ đọc `soullab_ro` (không đọc `memories` và cột `conversation_turns.context`).
- Không có job đêm của lab (Soul tự chạy phân tích đêm của chính nó; lab chỉ đọc và hiển thị).
- Mọi thay đổi mã từ vòng cải tiến đều đi qua worktree và nút duyệt **Merge** của chủ sở hữu; không tự gộp.
- Khởi động lại service và `git push` chỉ chạy ở màn **Vận hành & Phát hành**, khi chủ sở hữu bấm và sau khi xem đúng lệnh sẽ chạy (quyết định 03/12/2026).

## Hệ sinh thái: vòng đời của mọi project (từ 03/12/2026)

Lab bao trọn vòng đời project của chủ sở hữu: **khởi tạo → cải tiến → kiểm → phát hành → vận hành → phản hồi → ngủ đông**. Chi tiết và bất biến: [docs/ecosystem.md](docs/ecosystem.md).

- **Nhà:** mọi repo trong `~/Desktop/workspace/personal` (git, loại project, giai đoạn, cổng theo Dev Hub, đang chạy hay tắt) và mục “Hôm nay nên làm gì” rút từ dữ kiện, không gọi model.
- **Tạo project mới:** danh sách việc theo loại project (thư mục, git, tệp nền, khối cổng Dev Hub, Docker hoặc manifest, đăng ký lab, AI dựng nền theo skill `project-ai-bootstrap`, commit, GitHub riêng tư); bấm **Khởi tạo** thì từng dòng tick dần, lỗi ở đâu dừng ở đó và **Chạy tiếp** được.
- **Vận hành & Phát hành** (theo project): bật / tắt / khởi động lại / log, sức khỏe, khóa `.env` còn thiếu (chỉ so tên khóa), phát hành có điểm quay lại, quét log lỗi thành ticket.
- Cổng và tên miền đọc từ `dev-hub/projects.yml`; lab không giữ danh sách cổng riêng.
- Ticket của chính project My Lab: sau khi Merge, lab tự chạy `scripts/build-app.sh` và mở lại app (chờ việc đang chạy xong), để app đang dùng không cũ hơn `main`.
- Project ngoài SoulCore chỉ có cửa “Lệnh kiểm”: mỗi project phải có ít nhất một lệnh kiểm (Cài đặt project), nếu không Merge không có gì chặn.

## Sửa My Lab ngay trong lab (từ 03/12/2026)

**⌥E** bật chế độ sửa: bấm vào vùng muốn đổi rồi gõ yêu cầu. Lab chụp vùng, gửi AI đúng đoạn mã của vùng đó, chọn cách xử lý
(chỉ cấu hình / sửa nhanh / ticket đầy đủ), build và kiểm trong bản tách dùng lâu dài, chụp lại vùng trên bản mới để so trước/sau.
**⌥⇧E** mở màn duyệt: áp dụng (merge, build, mở lại đúng màn), chỉnh lại, bỏ, quay lại, tắt/bật bằng cờ. Có thêm nút “Sửa lỗi này”
trên thông báo lỗi và “Ô riêng của project” cấu hình được không cần build lại. Chi tiết và bất biến: [docs/tweak.md](docs/tweak.md).

## Xem giao diện project web (từ 09/12/2026)

Project có `scripts/preview.sh` (và `scripts/screens.json`) thì: coder có lệnh chụp màn để tự nhìn giao diện, lab tự chụp các màn ở
khung điện thoại và máy tính sau lệnh kiểm (dải ảnh trong tab Diff), và **Trình duyệt project** (⇧⌘B) chạy bản xem thử của `main` hay
worktree của ticket: **⌥E** bấm vào phần tử, gõ điều muốn đổi, ghi thành ý cho ticket (đi kèm vòng code kế tiếp, có ảnh và file:dòng)
hoặc tạo ticket mới. Project không có lệnh kiểm nào thì cửa lệnh kiểm thành «chưa có bằng chứng», không tự xanh. Chi tiết:
[docs/preview.md](docs/preview.md).

## Một vòng cải tiến trong lab (theo cách SoulCore chạy từ 21/11/2026)

Mỗi bước là một nút bấm của chủ sở hữu (decisions.md Q34); lab không tự chạy bước kế. **Không việc nào tốn token hay lần gọi model được bắt đầu khi sếp chưa xác nhận đúng kế hoạch đó trong app.**

1. **Chọn việc, mục tiêu và ngân sách.** Tạo mục (mô tả là mục tiêu), lập kế hoạch, **Duyệt kế hoạch**. Khi có nhiều mục song song, nút **Kế hoạch N mục** mở màn xác nhận: mỗi mục hiện việc, loại, ngân sách lần gọi model, rủi ro xung đột (đoán từ “các file dự kiến sửa” trong thẻ kế hoạch, file dùng chung `PromptComposer.php`, `Understanding.php`, `ContextEngine.php`, `config/profiles.php`, `config/soul.php`) và thứ tự gộp đề nghị. Sếp duyệt tất cả, một phần hay không mục nào; mục chưa duyệt không đo được.
2. **Agent code trong worktree riêng.** Worktree mới rẽ từ `main` *như lúc đó* (không phải commit lúc tạo mục). Brief của mọi mục mang sẵn: Q29 (không vá regex/từ khóa cho một ca, không viết câu prompt nhắm một ca; thứ tự: câu trả lời tự làm → bước hiểu yêu cầu → lưới tối giản), không commit HTML sinh ra từ docs, nêu file dùng chung đã chạm, không ghi DB thật, không khởi động lại container. Sau khi code, lab chạy lệnh kiểm của dự án (SoulCore: `php-lint` trong container tạm, không gọi model) và ghi các file dùng chung bản vá đã chạm.
3. **Đo bằng model thật, trước (main) và sau (worktree).** Bộ đo lấy từ `eval/*.json` của dự án (tên, số ca, trạng thái `proposed` hay chuẩn, số lần đổi `criteria_changes`, chi phí điển hình). Chọn bộ, số lượt lặp, rồi **Xem kế hoạch đo**: bảng hiện lệnh chính xác, số lần chạy, ước lượng lần gọi so với ngân sách mục và ngày. Chỉ nút **Xác nhận và đo** mới chạy. Lab chia bộ thành đợt ≤ 12 ca (mục tiêu cấp 4: 3 ca), trước mỗi đợt kiểm: lệnh dừng, ngân sách, hàng đợi đo của cả máy, và **lượt chat thật gần nhất của sếp (đọc qua tài khoản chỉ đọc) phải cách ít nhất 10 phút**; không đọc được thì không chạy trừ khi sếp xác nhận “đang không chat”. Ca đo lỗi do nhà cung cấp được đo bù một lần và vẫn hiện là “chưa đo được”, không bao giờ là “trượt”. Ca đạt lẫn trượt trên cùng mã được đánh dấu dao động.
4. **Cửa Merge** (trong lõi, không chỉ ở nút). Bộ riêng của mục tốt hơn; bộ hồi quy không tụt (ca dao động tụt thì *cần sếp quyết*: đo lại hoặc ghi lý do); số đo cùng mã với worktree; test chỉ trượt lỗi đã biết (đọc câu “Lỗi test có sẵn” trong `state.md` của dự án, chạy test qua lab chỉ khi không có lượt đo nào); khóa trần regex (Q29) không tăng; review độc lập đã xong và mọi phát hiện đã xử lý. Cửa chưa xanh vì thiếu bằng chứng hay mơ hồ thì sếp chấp nhận kèm lý do (lưu và hiện trong bản xuất); cửa đã trượt thì không.
5. **Review độc lập** bằng `agy -p "<prompt>" --model gemini-4-neon-medium --mode plan --print-timeout 900s` chạy trong worktree. `agy` không chạy được lệnh nên diff được ghi ra tệp trong worktree (`.soul-lab-review/`, git bỏ qua) và prompt chỉ tên tệp. Phát hiện được tách thành danh sách; sếp hoặc lead bấm **Đã sửa** hoặc **Bác (ghi lý do)** từng cái. Sau sửa mã, review cũ thành cũ: cửa review đòi lượt hai.
   **Từng vòng** (04/12/2026): mỗi vòng code là một commit cuối vòng; tab Diff chọn được “Tổng”, “Vòng 1”, “Vòng N · so với vòng N−1” (file “sửa tiếp” hay “mới đụng”), mỗi vòng giữ bản vá riêng (`artifacts/item-N-rK.patch`). Lượt code lại nhận các ý kèm mã (`7#1`) và phải kết thúc bằng “BÁO CÁO TỪNG Ý”; review vòng sau mở đầu bằng “CHẤM Ý CŨ” (đã sửa / sửa một phần / chưa sửa), ý cũ chấm “đã sửa” được đánh dấu đã sửa, ý còn sót ghi `NỐI TIẾP: 7#3`. Lab tin người review trước, lời người code là lời tự báo; ticket cũ chưa có hai nguồn này thì chỉ đoán “có đụng file”, không bao giờ ghi “đã sửa”. Lõi: `RoundHistory.swift`; màn: `Views/RoundTrail.swift`.
6. **Merge** (chỉ vào nhánh mặc định, commit gộp mang số trước → sau lấy từ bằng chứng), rồi **lead đo lại trên main** (nút “Lead đo lại trên main” của mục đã gộp). Số của agent (lời khai) và số của lead được ghi tách nhau. Nhiều mục: gộp lần lượt, sau mỗi lần gộp mục còn lại thấy “main đã đi tiếp N commit”, bấm **Kéo main vào worktree** rồi đo lại.
7. **Xuất văn bản** (Q23: lab không tự ghi vào soul-core): dòng quyết định, ghi chú cho bảng cửa `levels.md` (giữ nguyên điểm, lead tự chấm), đề xuất `state.md`, mục lead log, câu commit Merge. Chỉ dùng bằng chứng đã ghi; chỗ thiếu ghi **THIẾU**.
8. **Cấp độ.** Màn Tổng quan có mục “Từng cửa” cho cấp hiện tại và cấp kế: ngưỡng, bằng chứng, và cái gì làm cửa tiến (vòng cải tiến, thời gian, hay sếp dùng thật; lab đọc từ chữ trong ngưỡng). Lab không ước lượng “còn bao nhiêu vòng”: `levels.md` không ghi một vòng đáng bao nhiêu điểm.

Ba khóa trung thực chưa được sếp quyết (khóa trần kích thước prompt từng phần, bộ đo giữ kín mà agent sửa không đọc được, tiêu chí bộ đo chỉ bên không viết bản vá mới được đổi) là **cửa tùy chọn, mặc định tắt**, bật từng khóa theo dự án khi sếp quyết. Việc lab đã cho thấy ngay: `criteria_changes` của từng bộ, và `PromptComposerTest` đang trượt (6295 so với trần 4560).

Mục loại **Đánh giá** được sửa `eval/` và `scripts/eval` (Q33); các loại mục khác thì không. Không mục nào được chạm `.env`, `storage/app/private`, `.claude/agents/soul-evaluator.md` hay commit `docs/**/*.html`.

### Cấu hình theo dự án (bảng `setting` của lab, khóa `round.*`)

Bộ hồi quy (mặc định SoulCore: `base-suite-v1`, `doc-export-v1`, `intent-suite-v1`), danh sách ca dao động theo ghi chép (`NOINVENT-DURATION`, `WEB-REAL-PUBLIC`, `MEM-CAL-TODAY`; ngoài ra lab tự quét các `result.json` đã lưu để tìm ca từng đạt lẫn trượt trên cùng mã), danh sách lỗi test đã biết (mặc định đọc từ `state.md`), ngân sách lần gọi model của mục (700) và của ngày (1.200) *do lab đặt, chờ sếp chốt*, số phút yên lặng trước khi đo (10), file dùng chung, lệnh chạy test, và ba khóa tùy chọn.

## Cài đặt & Chạy

```bash
# Chạy bộ unit test của lõi SoulLabKit (198 bài; không gọi model, không đụng ~/.soul-lab, dùng repo git tạm và tệp mẫu trong Tests/SoulLabKitTests/Fixtures)
swift test

# Build ứng dụng macOS (.app)
sh scripts/build-app.sh

# Mở ứng dụng
open "dist/My Lab.app"
```

Thử trên thư mục dữ liệu tạm, không đụng `~/.soul-lab/`:

```bash
# Tạo một mục mẫu đang chờ duyệt kết quả
SOUL_LAB_DEMO_ROOT=/tmp/soul-lab-demo SOUL_LAB_DEMO_REPO=/đường/dẫn/soul-core swift test --filter seedDemoRoot
# Mở app trên thư mục đó, vào thẳng tab Cải tiến & Duyệt
SOUL_LAB_ROOT=/tmp/soul-lab-demo SOUL_LAB_START=improvement .build/debug/SoulEvolutionLab

# Chạy thật một lượt review độc lập trên repo tạm (gọi model, khoảng 5–10 phút)
SOUL_LAB_LIVE_REVIEW=agy:gemini-4-neon-medium swift test --filter liveIndependentReview
```

## Kết nối DB chỉ đọc (tuỳ chọn cho màn Bằng chứng & Ngân sách)

1. Chạy file [sql/readonly-user.sql](sql/readonly-user.sql) một lần trên MySQL của SoulCore (thay `<MAT_KHAU_NG_NHIEN_DAI>`).
2. Tạo file `~/.soul-lab/secrets/mysql-ro.cnf` (`chmod 600`):
   ```ini
   [client]
   host=127.0.0.1
   port=13306
   user=soullab_ro
   password=<MAT_KHAU_NG_NHIEN_DAI>
   database=soulcore
   ```
3. Mở lại tab **Bằng chứng** hoặc **Ngân sách & Hiệu năng** và bấm làm mới.
