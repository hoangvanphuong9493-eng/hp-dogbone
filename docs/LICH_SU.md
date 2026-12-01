# Lịch sử phát triển HP Dogbone (tóm tắt từ phiên làm việc với Claude Code)

## v2.11.1 — bản gốc: kiểm tra an toàn
- Không truy cập mạng, không chạy lệnh hệ thống, không eval, không observer/timer chạy ngầm.
- Chỉ ghi thiết lập qua `Sketchup.write_default`.
- Điểm không nên có: mỗi lần khởi động tự ghi đè file loader `hp_dogbone.rb` trong thư mục Plugins (đã bỏ ở 2.12.0).
- Kết luận: không ảnh hưởng Windows; đơ/lag là do SketchUp chạy Ruby một luồng, thao tác nặng làm treo cả cửa sổ.

## v2.12.0 — tối ưu hiệu năng + bật lại mộng dogbone
- Dò tiếp xúc O(n²): cache vector thế giới, ma trận nghịch đảo, góc đầu tấm cho từng tấm;
  lọc nhanh cặp tấm không vuông góc hoặc hộp bao không chạm nhau.
- Log không `puts` liên tục ra Ruby Console (gây giật khi console mở); chỉ in khi lỗi hoặc khi bấm Console.
- Không bật console lặp lại cho từng tấm lỗi; chỉ 1 lần cuối thao tác.
- Hộp thoại: chạy thao tác nặng sau khi HtmlDialog đóng (`UI.start_timer` + cờ chống bắn lặp);
  đóng hộp thoại cũ khi mở lại; chỉ ghi thiết lập thay đổi.
- Xóa định nghĩa trùng `axis_extents`.
- Kiểu mộng: tùy chọn **Dogbone** (khoét bán nguyệt ở chân mộng, cung ăn vào thân mộng) / Mộng thẳng.
  Thông số: Ø dao, khử dao (chân mộng → mép xa vết khoét), số đoạn cung (2–48).
  Tấm không phải khối hộp 6 mặt → tự dùng mộng thẳng. Thông số cũ (không có `style`) → mộng thẳng.
- Kèm bản vẽ mẫu DXF (POLYLINE có bulge = cung thật) và ảnh xem trước.

## v2.12.1 — sửa lỗi "mộng dogbone tạo ra không phải khối kín (thể tích -1.0)"
- Nguyên nhân: tấm ABF/Fuji (dynamic component) có group lồng bên trong → SketchUp không coi là Solid,
  `inst.volume` luôn trả -1 dù hình học đúng (log: 6 mặt/12 cạnh → 26 mặt/72 cạnh là khối đùn kín hợp lệ).
- Sửa: bỏ kiểm tra bằng `inst.volume` cho dogbone, thay bằng `check_extrude`: mọi cạnh của tấm nối đúng 2 mặt
  (kín) + tổng diện tích bề mặt = 2×diện tích biên dạng + chu vi×bề dày (sai số 1%) + kích thước bao đúng.
  Bỏ qua group lồng.

## v2.12.2 — giao diện gọn
- 3 tab: Mộng dương · Mộng âm · Chung; nút "Tạo liên kết" cố định ở đáy; Enter = tạo, Esc = hủy.
- Gộp ô cùng loại thành 1 hàng (Trên/Dưới/Trái/Phải, Ø dao/Khử dao/Số đoạn, tag Ngoài/Trong);
  nhãn ngắn, giải thích đầy đủ trong tooltip.
- Hàng Dogbone tự ẩn khi chọn mộng thẳng; báo đỏ và chặn bấm Tạo khi khử dao < Ø dao hoặc > sâu mộng.
- "Số đoạn" chỉ nhận số nguyên; nhớ tab mở lần trước. Cửa sổ 470×560, không còn cuộn trang.

## v2.12.3 — chọn cả tủ, chỉ đánh mộng ngăn kéo
- Ô **Phạm vi** đầu tab Mộng dương: "Tất cả tấm" / "Chỉ hộp ngăn kéo (trước, sau, thành)".
- Nhận tấm ngăn kéo theo `fuji_dict.sheet_type`:
  đánh mộng FRONT_DRAWER, BACK_DRAWER, ENDL_DRAWER, ENDR_DRAWER, BOTTOM_DRAWER;
  bỏ qua DRAWER_DOOR (cánh), DRAWER_SUPPORT (thanh chặn cánh) và tấm của tủ.
- Tấm không có mã: nhận nếu tên tấm hoặc group/component cha chứa "ngăn kéo"/"hộc kéo"/"drawer".
- Log ghi số tấm được giữ, ví dụ `Phạm vi ngăn kéo: giữ 8/45 tấm (...)`.

## v2.12.4 — (người dùng chỉnh) gọi HP LINK sau thao tác
- Sau khi tạo/cập nhật/khôi phục thành công, gọi `HPLink3.after_external_edit(model, items)` nếu HP LINK được cài,
  để HP LINK tính lại dán cạnh trên các mặt vừa dựng lại.
- Đã kiểm tra: không có HP LINK → chạy bình thường; HP LINK lỗi → chỉ ghi log; thao tác lỗi → không gọi HP LINK.
- Lưu ý: HP LINK chạy sau `commit_operation` nên Ctrl+Z có thể cần bấm 2 lần (tùy HP LINK).

## v2.12.5 — sửa: đổi kích thước / đổi liên kết thì mất mộng, Cập nhật không tạo lại
- Nguyên nhân: đổi kích thước hoặc liên kết thì OneClick vẽ lại tủ thành tấm mới (mã mới), mộng mất theo.
  - Cập nhật chỉ tìm thông số đã lưu trên chính các tấm → tấm mới không có → báo "Chưa có liên kết nào" và dừng.
  - Tấm còn dữ liệu mộng cũ nhưng hình đã đổi → hỏi "đặt về HÌNH GỐC": bấm Có thì tấm bị dựng lại từ bản sao lưu
    với **kích thước cũ** (mất kích thước mới); bấm Không thì bị hủy, không có mộng.
- Sửa:
  - Model nhớ thông số lần tạo gần nhất (`NgamMong.params` trên model). Cập nhật dùng thông số này khi các tấm
    không còn thông số; model chưa có thông số (file cũ) thì mở hộp thoại Tạo liên kết thay vì báo lỗi.
  - `rebuilt_externally?`: khung bao tấm khác khung bao lúc vừa tạo mộng xong → tấm đã bị vẽ lại / đổi kích thước.
    Khi đó giữ nguyên hình hiện tại, bỏ bản sao lưu cũ, không hỏi, rồi tạo mộng mới theo kích thước mới.
  - Sửa tay bên trong tấm mà khung bao không đổi: vẫn hỏi như trước.
- Thêm `tests/` (API SketchUp giả lập) — 17 kiểm thử; bản 2.12.4 sai 7 trong số đó.

## v2.12.6 — sửa lỗi Khôi phục / Tạo bị dừng, thành ngăn kéo vẫn dán cạnh dưới
- Lỗi `undefined method '-' for "0mm":String` (main.rb:864, `rebuilt_externally?`): toạ độ SketchUp là `Length`,
  `JSON.generate` ghi Length thành chữ ("608mm") nên khung bao đã lưu là chữ, không phải số. Lỗi xảy ra ngay đầu
  Tạo / Cập nhật / Khôi phục nên cả thao tác bị hủy.
  - `def_stats` lưu khung bao, diện tích bằng số (`to_f`).
  - Thông số đã lưu dạng chữ (file làm bằng bản cũ) đọc lại bằng `String#to_l`, sai số 1 mm (chữ đã làm tròn);
    không đọc được thì so số mặt / diện tích. Lỗi đọc không còn làm dừng thao tác.
- Thành ngăn kéo vẫn dán cạnh dưới sau khi tạo lại mộng: HP Dogbone gọi `HPLink3.after_external_edit(items)`,
  hàm này lọc liên kết theo mã của tủ đang chọn. OneClick vẽ lại tủ thì tủ có mã mới, liên kết HP LINK còn mã cũ →
  không khớp, HP LINK không tính lại, cạnh dưới vẫn dán. Nay gọi `HPLink3.update(model, true)` (Cập nhật đầy đủ,
  im lặng): tìm lại tủ OneClick vẽ lại theo sheet_id, bỏ qua tủ không đổi; bỏ cạnh dưới của thành ngăn kéo có
  `Ngam_layer`. HP LINK bản cũ không có `update` thì vẫn dùng `after_external_edit`.
- Kiểm thử: 26 (thêm dữ liệu khung bao dạng chữ như SketchUp thật lưu, và cách gọi HP LINK).

## Kiểm tra tương thích SketchUp 2026
- SketchUp 2026 dùng Ruby 3.2; SketchUp đã thông báo bản sắp tới lên Ruby 3.4 (plugin Ruby thuần không cần build lại).
- Chạy toàn bộ plugin (API giả lập) trên Ruby 3.2.6 và 3.3.6, chế độ nghiêm ngặt: 0 lỗi, 0 cảnh báo.
- `require 'cgi'` vẫn có trong Ruby 3.2–3.4 (chỉ bị gỡ khỏi thư viện mặc định từ Ruby 4.0).

## Việc còn lại / gợi ý
- Thử thực tế trên SketchUp 2026 với một cụm ngăn kéo trước khi dùng cho cả tủ.
- Model có sẵn layer `Fuji_dogbone_male/female` và group "HP LINK — Dogbone âm / Biên mộng dương":
  kiểm tra để tránh khoét dogbone 2 lần khi xuất CNC.
