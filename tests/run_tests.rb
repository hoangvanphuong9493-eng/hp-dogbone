# encoding: UTF-8
# Chạy: ruby -I tests tests/run_tests.rb   (không cần SketchUp)
require_relative 'fake_sketchup'
require_relative '../hp_dogbone/main'

H = HpDogbone
$fail = 0
def check(name, ok)
  puts "#{ok ? 'OK  ' : 'SAI '} #{name}"
  $fail += 1 unless ok
end

# Khối hộp lx x ly x lz (mm) trong definition: 6 mặt, 12 cạnh có đỉnh thật
def box!(defn, lx, ly, lz)
  defn.entities.items.clear
  x, y, z = lx.mm, ly.mm, lz.mm
  faces = [x * y, x * y, x * z, x * z, y * z, y * z].map { |a| Sketchup::Face.new(a) }
  faces.each { |f| defn.entities << f }
  c = [0, x].product([0, y], [0, z]).map { |p| Sketchup::Vertex.new(Geom::Point3d.new(*p)) }
  pairs = (0...8).to_a.combination(2).select { |i, j| (i ^ j).to_s(2).count('1') == 1 }
  pairs.each { |i, j| defn.entities << Sketchup::Edge.new(faces.first(2), c[i], c[j]) }
  defn
end

L, HV, T = Geom::Vector3d.new(1, 0, 0), Geom::Vector3d.new(0, 0, 1), Geom::Vector3d.new(0, 1, 0)

# ---------------------------------------------------------------- biên dạng
pn = H::Panel.new(nil, Geom::Transformation.new, 'root', L, HV, T, 0.0, 600.mm, 0.0, 400.mm, 0.0, 18.mm)
def pn.inst; Sketchup::ComponentInstance.new(Sketchup::ComponentDefinition.new('Hông trái'), 'Hông trái'); end
prm = { 'len' => 8.0, 'm_up' => 5.0, 'm_down' => 5.0, 'side' => 'out', 'l_ext_up' => 0.0, 'l_ext_down' => 0.0,
        'tag_out' => 'A', 'tag_in' => 'B', 'style' => 'dogbone', 'cutter_d' => 6.0, 'relief' => 6.0, 'segs' => 12 }
s = H.tenon_spec(pn, 1, prm, Geom::Point3d.new(300.mm, -100.mm, 200.mm))
poly = H.tenon_outline(pn, [s])
area = H.poly_area(poly).to_mm.to_mm
check('dogbone: diện tích biên dạng đúng', (area - (600 * 400 + 8 * 390 - Math::PI * 9)).abs < 1)
check('thông số cũ (không có style) -> mộng thẳng', H.tenon_spec(pn, 1, prm.reject { |k, _| k == 'style' }, Geom::Point3d.new)[:style] == 'straight')

# ---------------------------------------------------------------- lọc ngăn kéo
mk = ->(name, st) { i = Sketchup::ComponentInstance.new(Sketchup::ComponentDefinition.new('G'), name); i.set_attribute('fuji_dict', 'sheet_type', st) if st; i }
check('ngăn kéo: FRONT_DRAWER được đánh mộng', H.drawer_part?(inst: mk.call('[614] Tấm trước', 'FRONT_DRAWER'), anc: []))
check('ngăn kéo: DRAWER_DOOR bị bỏ qua', !H.drawer_part?(inst: mk.call('[620] Cánh ngăn kéo', 'DRAWER_DOOR'), anc: []))
check('ngăn kéo: thành tủ không mã bị bỏ qua', !H.drawer_part?(inst: mk.call('Thành trái', nil), anc: []))

# ------------------------------------------- tấm đã tạo mộng rồi bị sửa / vẽ lại
# Tạo trạng thái giống plugin để lại sau khi tạo mộng: hình 608 mm (có mộng 8 mm),
# bản sao lưu 600 mm, stats = 600, stats_after = 608
def tenoned(model, name)
  defn = Sketchup::ComponentDefinition.new(name)
  bk = model.definitions.add("NM_BK_#{name}")
  box!(bk, 600, 18, 400)
  box!(defn, 608, 18, 400)
  defn.set_attribute(HpDogbone::DICT, 'bk', bk.name)
  defn.set_attribute(HpDogbone::DICT, 'stats', JSON.generate(HpDogbone.def_stats(bk)))
  defn.set_attribute(HpDogbone::DICT, 'stats_after', JSON.generate(HpDogbone.def_stats(defn)))
  defn
end
bbx = ->(d) { (H.def_stats(d)['bb'][3] - H.def_stats(d)['bb'][0]).to_mm.round(1) }

m = Sketchup::Model.new
a = tenoned(m, 'A')
check('không sửa gì: không coi là bị vẽ lại', !H.rebuilt_externally?(a))
H.restore_definition(m, a)
check('không sửa gì: Cập nhật khôi phục từ bản sao lưu (600 mm) để tạo lại mộng', bbx.call(a) == 600.0)
check('không sửa gì: bỏ bản sao lưu + thuộc tính', m.definitions['NM_BK_A'].nil? && a.attribute_dictionary(H::DICT).nil?)

m = Sketchup::Model.new
b = tenoned(m, 'B')
box!(b, 700, 18, 400) # OneClick kéo dài tấm lên 700 mm, mộng mất
check('OneClick đổi kích thước: nhận ra tấm bị vẽ lại', H.rebuilt_externally?(b))
check('OneClick đổi kích thước: KHÔNG hỏi "đặt về hình gốc"', H.modified_defs([b]).empty?)
UI.boxes.clear
check('OneClick đổi kích thước: Tạo liên kết không bị chặn', H.confirm_modified([b]) && UI.boxes.empty?)
H.restore_definition(m, b)
check('OneClick đổi kích thước: GIỮ kích thước mới 700 mm (không trả về 600)', bbx.call(b) == 700.0)
check('OneClick đổi kích thước: bỏ bản sao lưu cũ + thuộc tính', m.definitions['NM_BK_B'].nil? && b.attribute_dictionary(H::DICT).nil?)

m = Sketchup::Model.new
c = tenoned(m, 'C')
box!(c, 600, 18, 400) # OneClick vẽ lại cùng kích thước, mộng mất
check('OneClick vẽ lại cùng kích thước: nhận ra, giữ hình hiện tại', H.rebuilt_externally?(c) && (H.restore_definition(m, c); bbx.call(c) == 600.0))

m = Sketchup::Model.new
d = tenoned(m, 'D')
d.entities << Sketchup::Face.new(1.0) # sửa tay bên trong, khung bao không đổi
check('sửa tay bên trong (khung bao giữ nguyên): vẫn hỏi như trước', H.modified_defs([d]) == [d])

# ---------------------------------------------------------------- Cập nhật
def group_with_box(name)
  g = Sketchup::Group.new(box!(Sketchup::ComponentDefinition.new(name), 450, 17, 150), name)
  g
end
calls = []
H.define_singleton_method(:generate) { |_m, _items, p| calls << p; [1, 1, 1, []] }
opened = []
H.define_singleton_method(:run_generate) { opened << true }

m = Sketchup::Model.new
Sketchup.model = m
m.selection.replace([group_with_box('[614] Tấm trước')])
m.set_attribute(H::DICT, 'params', JSON.generate('len' => 10.0, 'style' => 'dogbone', 'scope' => 'drawer'))
calls.clear
H.run_update
check('Cập nhật sau khi OneClick vẽ lại: dùng thông số lần tạo gần nhất của model', calls.size == 1 && calls[0]['len'] == 10.0 && calls[0]['scope'] == 'drawer')

m = Sketchup::Model.new
Sketchup.model = m
m.selection.replace([group_with_box('[614] Tấm trước')])
calls.clear; opened.clear
H.run_update
check('Cập nhật khi model chưa có thông số: mở hộp thoại Tạo liên kết', calls.empty? && opened.size == 1)

puts($fail.zero? ? "\nTất cả kiểm thử đạt." : "\n#{$fail} kiểm thử SAI.")
exit($fail.zero? ? 0 : 1)
