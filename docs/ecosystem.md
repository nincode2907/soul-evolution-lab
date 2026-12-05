# My Lab — hệ sinh thái cho mọi project (quyết định của chủ sở hữu, 03/12/2026)

Lab không còn chỉ là trạm cải tiến của SoulCore: nó bao trọn vòng đời mọi project trong `~/Desktop/workspace/personal`.

```
Ý tưởng → Khởi tạo → Xây & Cải tiến → Kiểm → Phát hành → Vận hành → Phản hồi ─┐
                         ▲                                                    │
                         └──────────── ticket mới từ lúc chạy thật ───────────┘
                                                        (hoặc) Ngủ đông / Lưu trữ
```

## Quyết định

1. **Dev Hub là danh sách cổng duy nhất.** Lab đọc `dev-hub/projects.yml` (khối cổng, service, tên miền) và chỉ ghi vào đó một việc: thêm mục cho project mới sinh, theo đúng luật của Dev Hub (khối 100 cổng đầu tiên từ 15000 chưa ai giữ và không có gì đang nghe).
2. **Phạm vi:** mọi thư mục project trong `personal/` (kể cả thư mục nhóm như `tdtu-gpa/`), trừ mã của người khác (`JARVIS/`) và git worktree của repo khác.
3. **Quyền mới, chỉ ở màn Vận hành & Phát hành:** lab được khởi động lại service và `git push`. Vòng cải tiến (ticket → worktree → Merge) giữ nguyên các bất biến cũ.
4. **Khởi tạo project dùng skill của chủ sở hữu** (`~/.claude/skills/project-ai-bootstrap`): lab đưa nguyên văn skill vào gói gửi AI cùng ý tưởng và các dữ kiện lab đã chốt (thư mục, loại, khối cổng).

## Bất biến của phần vận hành và phát hành

- Không lệnh nào chạy khi chủ sở hữu chưa thấy đúng lệnh đó và bấm xác nhận.
- Lệnh chỉ chạy trong thư mục của chính project; lab không đụng container, volume hay cổng của project khác, không đụng `codex-server`.
- Phát hành từ chối khi repo còn file chưa commit. Thứ tự: kiểm → build → khởi động → kiểm sức khỏe → gắn tag → push; tag chỉ gắn khi các bước trước đạt.
- Bản phát hành trước luôn là điểm quay lại: “Quay lại” build và chạy mã của tag đó rồi đưa thư mục về nhánh; nhánh không bị dời.
- `.env`: lab chỉ so **tên khóa** với `.env.example`, không đọc giá trị.
- Khởi tạo không bao giờ ghi đè file đang có; chạy lại chỉ làm các bước còn thiếu. Repo GitHub tạo ra luôn là riêng tư.

## Mã

| Việc | Lõi (`SoulLabKit`) | App |
|---|---|---|
| Registry Dev Hub, dò cổng | `DevHub.swift` | — |
| Danh mục, loại project, giai đoạn, “Hôm nay nên làm gì” | `Portfolio.swift` | `HomeView` |
| Bật/tắt/log, container, sức khỏe, khóa `.env`, lỗi trong log | `ProjectOps.swift` | `OperateView` |
| Phát hành, tag, lịch sử, quay lại | `Release.swift` | `OperateView` |
| Khởi tạo project theo danh sách việc | `ProjectBirth.swift` | `NewProjectSheet` |

Trạng thái chung của các màn: `EcosystemStore`. Lệnh vận hành và các bước phát hành lưu theo project trong bảng `setting` (`ops.config`, `release.steps`, `release.history`); lab đề xuất theo loại project và chủ sở hữu sửa được.

## Chưa làm

- Phản hồi mới chỉ có nguồn log; chưa có nguồn DB chỉ đọc cho project ngoài SoulCore.
- Extension: lab đóng gói `.zip` và gắn tag; đưa lên Chrome Web Store vẫn làm tay.
- “Ngủ đông” là dấu lưu trữ và gợi ý tắt service; lab không tự xóa volume hay image.
- Bước AI dựng nền và bước tạo repo GitHub chưa có test tự động (gọi model thật, tạo repo thật).
