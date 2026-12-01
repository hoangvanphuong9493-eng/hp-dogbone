# Quy tắc làm việc với HP Dogbone

Yêu cầu của chủ dự án: **những gì đang ổn định thì KHÔNG sửa** — tránh thêm chức năng / sửa lỗi lại làm hỏng phần đang chạy tốt.

## Khi sửa lỗi hoặc thêm chức năng
- Chỉ sửa đúng chỗ gây lỗi / đúng chỗ cần thêm. Không tái cấu trúc, đổi tên, dọn dẹp, "tối ưu" hay đổi giao diện
  ở phần không liên quan, kể cả khi thấy có thể viết đẹp hơn.
- Không đổi hành vi mặc định đang dùng (thông số mặc định, tên tag, tên group `Mong_layer` / `Ngam_layer`,
  thuộc tính `NgamMong`, cách gọi HP LINK) trừ khi chủ dự án yêu cầu.
- Thay đổi chạm vào dữ liệu đã lưu trong file .skp (thuộc tính `NgamMong`, bản sao lưu `NM_BK_*`) phải đọc được
  dữ liệu do các bản cũ ghi. Toạ độ SketchUp là `Length`: JSON ghi Length thành chữ ("608mm") — luôn `.to_f`
  trước khi lưu và đọc lại bằng `HpDogbone.num`.
- Muốn sửa thêm chỗ khác thấy được trong lúc làm: hỏi chủ dự án trước, không tự sửa.

## Trước khi đóng gói / đẩy lên GitHub
- Mỗi lỗi sửa phải có kiểm thử trong `tests/run_tests.rb` tái hiện được lỗi trên bản cũ và đạt trên bản mới.
- Chạy toàn bộ kiểm thử, phải đạt hết (Ruby 3.2 = SketchUp 2024–2026):
  `ruby -W:deprecated -w --enable-frozen-string-literal -I tests tests/run_tests.rb`
- Tăng `VERSION` (`hp_dogbone.rb`) và `BUILD` (`hp_dogbone/main.rb`) giống nhau, đóng gói bằng `tools/build_rbz.sh`.
- Giữ các file .rbz cũ trong `dist/` để có thể quay lại bản trước.
- Ghi thay đổi vào `docs/LICH_SU.md`: nguyên nhân, cách sửa, phần nào không đụng tới.
