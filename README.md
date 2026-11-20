# Soul Evolution Lab

Ứng dụng macOS gốc viết bằng **Swift / SwiftUI** làm trạm điều hành vòng tiến hóa cho SoulCore (và về sau nhiều dự án): xem trạng thái & git, đọc bằng chứng từ DB chỉ đọc, theo dõi ngân sách ngày, lập kế hoạch cải tiến với `claude` / `agy`, chạy trong worktree cô lập, đo kiểm và duyệt Merge/Discard.

Thiết kế chi tiết: [docs/design.md](docs/design.md).

## Nguyên tắc

- Tách hẳn khỏi `soul-core`. Dữ liệu riêng của lab nằm tại `~/.soul-lab/` (ngoài cả hai repo).
- Không lưu bí mật, token hay nội dung hội thoại trong repo này.
- Lab chỉ đọc DB SoulCore qua tài khoản chỉ đọc `soullab_ro` (không đọc `memories` và cột `conversation_turns.context`).
- Không có job đêm của lab (Soul tự chạy phân tích đêm của chính nó; lab chỉ đọc và hiển thị).
- Mọi thay đổi vào `soul-core` đều đi qua worktree và nút duyệt **Merge** của chủ sở hữu; không tự gộp, không `git push`.

## Cài đặt & Chạy

```bash
# Chạy bộ unit test của lõi SoulLabKit
swift test

# Build ứng dụng macOS (.app)
sh scripts/build-app.sh

# Mở ứng dụng
open "dist/Soul Evolution Lab.app"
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
