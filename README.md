# HP Dogbone

Plugin SketchUp sinh **mộng dương** (tenon) ở đầu tấm và **layer mộng âm** (face trên tấm bên) cho tủ/ngăn kéo,
có tag riêng cho từng layer để xuất CNC (ABF). Tự tìm các tấm trong group lồng nhau, tự nhận hệ trục từng tấm.

## Cài đặt
1. Tải file `.rbz` mới nhất trong thư mục [`dist/`](dist/), rồi SketchUp → *Extensions → Extension Manager → Install Extension* → chọn file đó.
2. Plugin chưa ký số: nếu không hiện, vào *Extension Manager → Settings* chọn *Approve Unidentified Extensions*.
3. Mỗi phiên bản SketchUp (2023, 2026…) có thư mục Plugins và thiết lập riêng → cài lại cho từng bản.

## Sử dụng
- **Tạo liên kết**: chọn cụm tủ → chọn thông số trong 3 tab (Mộng dương · Mộng âm · Chung) → Enter.
- **Phạm vi = Chỉ hộp ngăn kéo**: chọn cả tủ nhưng chỉ đánh mộng tấm trước/sau/thành ngăn kéo
  (nhận theo `fuji_dict.sheet_type` = FRONT/BACK/ENDL/ENDR/BOTTOM_DRAWER, hoặc tên group chứa "ngăn kéo"/"hộc kéo"/"drawer").
- **Kiểu mộng Dogbone**: khoét bán nguyệt ở 2 chân mộng (Ø dao, khử dao, số đoạn cung — nên 12).
- **Cập nhật**: tạo lại mộng theo thông số đã lưu sau khi đổi kích thước tấm hoặc sau khi OneClick vẽ lại tủ
  (tấm không còn thông số thì dùng thông số lần tạo gần nhất của model).
- **Khôi phục**: bỏ toàn bộ mộng/ngàm/layer, trả tấm về biên dạng gốc.
- **Console**: xem nhật ký (log chỉ in ra Ruby Console khi bấm nút này hoặc khi có lỗi).

## Tương thích
Ruby thuần, không có C extension. Đã chạy kiểm tra trên Ruby 3.2.6 (SketchUp 2024–2026) và 3.3.6 với
`-w -W:deprecated --enable-frozen-string-literal`: 0 lỗi, 0 cảnh báo.

## Cấu trúc thư mục
```
hp_dogbone.rb            file loader (đăng ký extension với SketchUp)
hp_dogbone/main.rb       toàn bộ mã plugin
hp_dogbone/icons/        icon toolbar (SVG)
dist/                    file .rbz để cài
docs/LICH_SU.md          lịch sử phân tích và sửa lỗi
tools/build_rbz.sh       đóng gói lại .rbz từ mã nguồn
tests/                   kiểm thử chạy ngoài SketchUp (API giả lập)
CLAUDE.md                quy tắc sửa mã: không đụng phần đang ổn định
```

## Kiểm thử
```
ruby -I tests tests/run_tests.rb
```

## Đóng gói
Sửa mã xong, tăng `VERSION` trong `hp_dogbone.rb` và `BUILD` trong `hp_dogbone/main.rb` (phải giống nhau), rồi chạy:
```
tools/build_rbz.sh
```

Xem [docs/LICH_SU.md](docs/LICH_SU.md) để biết lịch sử phân tích và sửa lỗi.
