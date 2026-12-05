# Sửa My Lab — đổi lab ngay trong lab (quyết định của chủ sở hữu, 03/12/2026)

Lab phải thích nghi liên tục với các project, nên chủ sở hữu đổi lab ngay trên màn đang dùng, không phải mở VS Code.
Ý tưởng lấy từ Tweakable (app “dẻo”, AI sửa chính app đó, duyệt trước khi áp, có lịch sử để quay lại). Lab thêm bảy điều:

1. **Chọn vùng.** ⌥E (hoặc nút “Sửa”) bật chế độ sửa: mỗi vùng có `.editable("id", "Tên")` hiện viền khi rê chuột.
   Trình biên dịch tự ghi file và dòng (`#fileID`, `#line`), nên yêu cầu đi thẳng tới đúng view. Vùng lặp (mỗi project một thẻ)
   nhớ thẻ thứ mấy được bấm.
2. **Ba cách xử lý.** Lab gợi ý, chủ sở hữu đổi được:
   - *Chỉ đổi cấu hình*: ô riêng của project. AI chỉ viết JSON, áp ngay, không build.
   - *Sửa nhanh*: một vùng, vài file. Không lập kế hoạch dài: AI viết trước **checklist việc cần code**, sếp tick/sửa/thêm/xoá và
     bấm “Duyệt và làm” thì AI mới code đúng các việc đã tick (ô “Duyệt checklist trước khi code” trong ô soạn yêu cầu, mặc định bật,
     nhớ lựa chọn lần trước; tắt thì AI code luôn; chỉnh lại sau khi xem kết quả và việc dọn cờ không lập checklist). Sau đó một model sửa trong bản tách, lab build, chạy test lõi khi lõi đổi,
     model tự sửa lỗi biên dịch/test tối đa 2 lần, rồi chụp trước/sau.
   - *Ticket đầy đủ*: logic, dữ liệu, nhiều màn, hoặc chạm phần được bảo vệ. Tạo ticket cho project “My Lab”.
3. **Sửa lỗi tại chỗ.** Nút “Sửa lỗi này” trên mọi thông báo lỗi; lần mở sau khi app tự tắt thì hỏi kèm báo cáo của macOS.
   Lab gom lỗi, log, 20 thao tác cuối, commit đang chạy. Lỗi ở lõi: AI viết test tái hiện trước; lab chạy test đó trên mã cũ
   (phải hỏng) và mã mới (phải qua). Không phải lỗi của lab thì AI không sửa gì, chỉ giải thích.
4. **Ô riêng của project.** Trang Tổng quan và Vận hành có chỗ cắm ô: kết quả lệnh, con số, nội dung file, link, nút chạy lệnh.
   Sửa tay (“Sửa ô”) hoặc nhờ AI (“Nhờ AI thêm ô”). Lưu ở bảng `setting` của lab (khóa `slots` theo project).
5. **Trước và sau.** Bản mới chạy trên bản sao dữ liệu (`SOUL_LAB_PREVIEW=1`), cùng cỡ cửa sổ, tự chụp đúng vùng rồi tắt. Lab so điểm ảnh,
   tô đỏ và đóng khung chỗ khác. “Mở bản xem thử” mở bản mới để bấm thử.
6. **Nhớ ý chủ sở hữu.** Câu dặn khi bỏ hoặc chỉnh lại có thể thành luật (tab “Luật của sếp”); luật đang bật và các lần sửa trước
   ở cùng vùng đi kèm mọi yêu cầu sau.
7. **Gom và công tắc.** “Thêm vào giỏ” rồi “Làm hết”: một lần build cho nhiều chỉnh. Thay đổi giao diện nằm sau cờ
   (`TweakFlags.pick("t12", mới, cũ)`), tắt/bật ngay không build; “Giữ hẳn” tạo yêu cầu dọn cờ.

## Chốt: commit và phiên bản

Ticket đã áp dụng bằng bản vá (mã chạy lúc đó chưa commit) có nút **“Chốt: AI đề xuất commit”**: AI viết tiêu đề, mô tả và gợi ý
nâng phiên bản (giữ nguyên / patch / minor / major); sếp sửa rồi xác nhận mới commit, chỉ các file của ticket. Phiên bản hiện tại đọc từ
tag git, file `VERSION` / `package.json` / `pyproject.toml` / `Cargo.toml`, hoặc tiêu đề commit dạng “v1.8: …”. Nâng phiên bản giữ dạng cũ
(`v1.0 → v1.1`, `v2.0`, `v1.0.1`) và ghi bằng cách đổi tiêu đề commit, sửa file phiên bản, hoặc gắn tag. “Git của project” (AI chuẩn bị
commit) có cùng bước chọn phiên bản cho commit cuối, hỏi xác nhận trước khi commit.

## Chi phí

Mọi lượt gọi AI của “Sửa My Lab” (lập checklist, code, tự sửa lỗi build, đề xuất commit) ghi vào bảng `job` của project My Lab, nên hiện ở
“Báo cáo” của project (chi phí 7 ngày, số lượt chạy). Lượt gọi không thuộc ticket nào lưu với `item_id` rỗng; bảng `job` bản cũ bắt buộc
có ticket nên đã từ chối các dòng này, lab dựng lại bảng và đọc lại các lượt cũ từ file log (một lần).

## Bất biến

- Mọi thay đổi mã làm trong **một** bản tách dùng lâu dài (`~/.soul-lab/worktrees/my-lab/tweak-workspace`), mỗi yêu cầu một nhánh
  `tweak/tN`. `.build` của bản tách được giữ, nên build sau thay đổi nhỏ là build tăng dần.
- Bản sửa dựng từ đúng mã đang chạy: commit cuối, cộng phần chưa commit nếu có (lab chụp thành một commit riêng bằng index tạm,
  không đụng index, file hay nhánh của repo).
- Không gì vào repo lab khi chủ sở hữu chưa bấm “Áp dụng”. Áp dụng → `scripts/build-app.sh` → mở lại app đúng màn.
  Dựng từ mã đã commit: merge `--no-ff` (repo có sửa dở ở cùng file thì từ chối). Dựng từ mã chưa commit: vá thẳng vào file,
  không commit (`tweaks/tN/applied.patch`); file đã đổi khác từ lúc sửa thì từ chối, bấm “Thử lại”.
- Bản tách của “Sửa My Lab” không hiện trong danh sách worktree của project, và xoá ticket không bao giờ xoá nó.
- Không mở lại app khi đang có ticket, lượt đo hay yêu cầu sửa khác chạy: chờ xong rồi tự mở.
- Phần được bảo vệ (máy chạy ticket, `LabDatabase`, chính cơ chế “Sửa My Lab”, `Package.swift`, `scripts/`) không áp dụng nhanh được.
- File ngoài vùng đã chọn cần chủ sở hữu tích đồng ý riêng.
- Project “My Lab” (lab tự đăng ký ở yêu cầu đầu tiên) ở chế độ “Hỏi trước lần đầu” như mọi project: lần đầu mỗi model, lab hỏi chủ sở hữu có cho gửi mã không.
- Bản xem thử không ghi vào repo thật: lệnh shell, CLI AI và mọi lệnh git ghi đều bị chặn (`PreviewGuard`).
- “Quay lại” = `git revert` commit merge (hoặc gỡ bản vá), build lại, mở lại. Ô riêng quay về cấu hình trước.

## Mã

| Việc | Lõi (`SoulLabKit`) | App |
|---|---|---|
| Mô hình, kho lưu `~/.soul-lab/tweaks/` | `Tweak/TweakModels.swift` | |
| Đoạn mã của vùng, dữ liệu nó dùng, bản đồ kiểu, gợi ý cách xử lý, brief | `Tweak/TweakContext.swift` | |
| Bản tách, commit, build, test, chứng minh test tái hiện, bản sao dữ liệu, chụp, áp dụng, quay lại | `Tweak/TweakRunner.swift` | |
| So ảnh | `Tweak/ImageDiff.swift` | |
| Cờ, chặn ghi ở bản xem thử | `Tweak/TweakFlags.swift` | |
| Ô riêng của project | `ProjectSlots.swift` | `Views/ProjectSlotsView.swift` |
| Hàng chờ, chạy, áp dụng, mở lại, báo cáo tự tắt | | `Tweak/TweakCenter.swift` |
| `.editable`, chế độ sửa, giỏ, ô soạn | | `Tweak/Editable.swift` |
| Màn duyệt | | `Tweak/TweakCenterView.swift` |

Thêm vùng mới: gắn `.editable("man.vung", "Tên tiếng Việt")` vào chỗ gọi section trong `body`. Lab tự kéo cả khai báo của section
được gọi ở dòng đó vào brief.

Thử cả luồng trên bản clone, không đụng repo và dữ liệu thật:

```sh
SOUL_LAB_ROOT=/tmp/labroot SOUL_LAB_REPO=/tmp/labclone SOUL_LAB_START=home \
SOUL_LAB_AUTOTWEAK="home.header|Chữ tiêu đề to hơn" .build/debug/SoulEvolutionLab
```
