# Xem giao diện project web (quyết định của chủ sở hữu, 09/12/2026)

Coder của Lingora báo nhiều vòng liền «không có công cụ trình duyệt nên mới chỉ build được, chưa xem tận mắt», và ba mốc đã gộp
với phần Rust chưa từng biên dịch vì project không có lệnh kiểm. Lab thêm ba thứ: cửa lệnh kiểm không còn im lặng, ảnh chụp màn
sau mỗi vòng code, và trình duyệt trong lab để sếp chỉ đúng chỗ cần sửa.

## Project tự nói cách xem nó

- `scripts/preview.sh`: dựng bản xem thử của cây mã đang đứng (repo hoặc worktree của ticket). Nhận `PREVIEW_PORT` (giao diện),
  `PREVIEW_API_PORT`, `PREVIEW_DATA_DIR` (dữ liệu riêng, bản sao, không bao giờ là dữ liệu thật). Chạy tới khi nhận SIGTERM thì tự
  dọn (container, dev server). Script không được `exec` sang tiến trình khác: lab nhận ra script của nó qua dòng lệnh.
- `scripts/screens.json`: các màn cần chụp, theo khung (`mobile` 390×844, `desktop`…), có thể kèm thao tác (`click`, `fill`,
  `waitFor`…). Route dạng hash (`/#/review`) được.
- Cổng: 20 cổng cuối của khối Dev Hub của project (Lingora: 16280–16299), tránh cổng app thật và cổng coder hay dùng.

Project không có `scripts/preview.sh` thì không có gì ở trang này: lab không đoán cách chạy project.

## Ảnh chụp sau lệnh kiểm (`LabShot`)

- Công cụ chung `~/.soul-lab/tools/lab-shot` (Playwright bản cố định, dùng Chromium/WebKit đã có trên máy): dựng bản xem thử, chụp,
  tắt. Lab ghi lại script mỗi lần dùng, cài Playwright một lần.
- Coder: brief của vai viết mã có mục «Xem giao diện» kèm đúng lệnh (`LAB_SHOT_PORTS=… sh …/lab-shot.sh [--only id] [--viewports
  mobile] [--routes "/#/…"]`), mở ảnh bằng Read để tự nhìn. Chỉ có khi worktree có `scripts/preview.sh`.
- Lab: sau lệnh kiểm, chụp vào `artifacts/item-N-rK-shots/` (ảnh + `manifest.json`: lỗi console, request hỏng, tràn ngang). Thẻ
  «Kiểm tra của lab» có một dòng tóm tắt, tab Diff có dải ảnh (điện thoại trước), bấm để mở ảnh gốc. Chụp hỏng không chặn Merge.
- Ảnh nằm ngoài repo, không commit.

## Cửa lệnh kiểm

Project không có lệnh kiểm nào: thẻ kết quả ghi `lệnh kiểm: project chưa có lệnh nào`, cửa «Lệnh kiểm và đường dẫn cấm» thành *chưa
có bằng chứng* (sếp chấp nhận được, kèm lý do), không còn tự xanh.

## Trình duyệt project (⇧⌘B, menu «Xem giao diện», hoặc «Mở trong trình duyệt» trên dải ảnh)

- Chọn project, bản (`main` hay `#N` có worktree), khung (điện thoại 390×844, máy tính bảng 820×1180, máy tính 1440×900), bấm
  «Chạy bản xem thử». Trang chạy trong WebKit, cùng engine Safari trên iPhone. Đóng cửa sổ hay «Tắt» thì bản xem thử dừng; app bị
  tắt ngang thì lần mở trình duyệt hay lần chạy bản xem thử sau dọn các bản còn sót (`tmp/preview-pids`).
- **⌥E** (khi cửa sổ trình duyệt đang được chọn): rê chuột thấy viền và file:dòng của phần tử (Svelte dev gắn `__svelte_meta.loc`),
  bấm để chọn, Esc để thôi. Lab chụp phần tử và cả màn, tìm file trong cây mã (`src/App.svelte` → `web/src/App.svelte`).
- Gõ điều muốn đổi rồi:
  - **Ghi thành ý cho #N**: ý vào ticket đó, đi kèm brief của **vòng code kế tiếp** (vòng 1 hoặc code lại), một lần. Hộp «Code lại»
    hiện số ý đang chờ, và cho chạy vòng mới chỉ với các ý đó. Coder báo lại theo `UI1: đã sửa — file`.
  - **Ticket mới**: tạo ticket nháp «Giao diện: …» kèm ý đó.
- Ý chưa gửi bỏ được (dấu ×); ý đã gửi ghi «đã gửi cho vòng code N».

## Mã

| Việc | Lõi (`SoulLabKit/Preview`) | App |
|---|---|---|
| Công cụ chụp, cổng, brief, manifest | `LabShot.swift` | `Views/ShotsGallery.swift` |
| Chụp sau lệnh kiểm | `ImprovementEngine+Shots.swift` | |
| Bản xem thử chạy lâu, dọn bản sót | `PreviewSession.swift` | |
| Ý giao diện, nối vào brief | `UINotes.swift` (+ `ImprovementEngine` vòng 1 và code lại) | |
| Cửa sổ, ⌥E, JS chọn phần tử | | `Preview/ProjectBrowserModel.swift`, `Preview/ProjectBrowserView.swift` |

Thử trên bản sao dữ liệu, không đụng `~/.soul-lab`:

```sh
sqlite3 ~/.soul-lab/lab.sqlite ".backup /tmp/labroot/lab.sqlite"
SOUL_LAB_ROOT=/tmp/labroot SOUL_LAB_BROWSER=language-learn \
SOUL_LAB_BROWSER_PICK="header nav a:nth-of-type(2)|Menu gãy chữ hai dòng" .build/debug/SoulEvolutionLab
```
