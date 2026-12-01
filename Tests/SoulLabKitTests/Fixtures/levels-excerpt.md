### Cấp 3 — Trợ lý thực thi

Mục tiêu: sếp ra lệnh một việc, Soul làm xong việc đó bằng công cụ thật và ghi nhớ đúng điều cần nhớ.

| Cửa phải qua | Ngưỡng | Hiện có | Điểm |
|---|---|---|---:|
| Độ tin cậy | Lượt chat thành công từ 98% trong 14 ngày liên tiếp; có model dự phòng khi cổng chính tắt | Chat chạy với Haiku. Từ 20/11 có thử lại một lần khi cổng lỗi và model dự phòng `claude-sonnet-5-5` cùng cổng (không cứu khi cổng tắt hẳn; chưa có lượt thật nào dùng tới). `soul:reliability-report` ngày 20/11: 14 ngày 179 lượt, 14 hỏng (7,8%: 8 do cổng, 6 do lỗi ngân sách ngữ cảnh đã sửa); chuỗi 14 ngày sạch tính lại từ 20/11 (hôm nay 12/12) | 10/25 |
| Công cụ làm việc thật | Ít nhất 5 trong số: lịch, nhắc việc, ghi chú, xuất file, clipboard, danh bạ, chỉ đường; mỗi công cụ được sếp dùng thật ít nhất 3 lần | Tra web, đề xuất ký ức, chuẩn bị gọi và nhắn đã chạy. Xuất file đã bật 20/11 (sandbox chạy, công cụ đã đăng ký), clipboard đã vào `main`; cả hai chưa được sếp dùng thật | 17/25 |
| Ký ức động | Đề xuất ký ức bị từ chối oan dưới 5%; từ chối đúng không tính lỗi | 19/42 lần gọi bị từ chối. Phân loại 20/11 (đọc từng lượt trong `tool_calls`): **14 oan** (13 lần mô tả dự án ngày 16/11 bị gắn nhãn mục tiêu, đã sửa bằng `ChatMemoryProposal::kindFor`; 1 lần báo «tham chiếu chưa rõ» sai), **5 đúng** (model tự thêm chữ ngoài lời sếp, trích không nguyên văn, chỉ thị tạm). Tỉ lệ oan trước khi sửa: 33%. Sau sửa mới có 1 lần gọi thật (đạt), chưa đủ để kết luận; cần bộ đo riêng. **Bộ đo riêng 20/11** (`eval/memory-proposal-suite-v1.json`, 47 ca tổng hợp, chờ sếp duyệt): từ chối oan 3/36 (8,3%) trước sửa, **1/36 (2,8%) ở cả hai lượt sau sửa** trên `main`; nhận nhầm 2/11 (hai câu «sếp muốn đạt…» ra thẻ ký ức thay vì chuyển sang Mục tiêu, chờ sếp chốt cách xử lý). Chưa có số trên lượt dùng thật sau sửa | 15/25 |
| Bộ 20 việc đơn | Đạt từ 90% trên 20 việc đơn lẻ do evaluator soạn, model thật | 20/11 trên `main` sau khi sửa: **19/20 (95%)**, một lần chạy. Việc trượt: tra web thật, do kiểm tra tự động đòi đường link (người chấm cho đạt). Cần thêm lần chạy và 25 biến thể sếp duyệt để chắc. Cuối ngày 20/11 sau các lần gộp: **20/20** ở hai lần đo riêng (nhánh ý định và mã cuối); MEM-CAL-TODAY từng trượt vì phụ thuộc bước hiểu yêu cầu, đã sửa | 24/25 |

### Cấp 4 — Đặc vụ theo mục tiêu

Mục tiêu: sếp giao đích đến, Soul tự lập kế hoạch, làm, đọc kết quả, đổi cách khi hỏng, và lần sau không lặp lỗi cũ.

| Cửa phải qua | Ngưỡng | Hiện có |
|---|---|---|
| Hoàn thành mục tiêu nhiều bước | 10 mục tiêu từ 5 bước trở lên, hoàn thành ít nhất 7 mà sếp không phải chỉ từng bước | Bộ chạy nhiều bước đã có, đang tắt ở mọi profile |
| Tự vượt lỗi | Trong các lần công cụ lỗi giữa chừng, ít nhất 70% được Soul tự xử lý hoặc hỏi lại đúng một câu | Chưa đo |
| Tự chẩn đoán | Tìm đúng từ 70%, báo nhầm tối đa 30% trên lỗi mới chưa dùng để phát triển | 9/18 ổn định với Haiku, cao nhất 11/18; bài thi hiện là tập phát triển |
| Học quy trình | Tỉ lệ lỗi lặp lại cùng loại giảm qua bốn tuần liên tiếp | Sổ tiến hóa đã có; chưa có bài học nào chứng minh tác dụng |
| Dừng và làm tiếp | Sếp dừng được giữa chừng và bảo làm tiếp, không mất phần đã xong | Đã có trong bộ chạy nhiều bước |

