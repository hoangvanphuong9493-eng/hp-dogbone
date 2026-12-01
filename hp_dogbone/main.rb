# encoding: UTF-8
require 'sketchup.rb'
require 'json'
require 'cgi'

module HpDogbone
  BUILD = '2.12.6'.freeze
  DICT = 'NgamMong'.freeze
  PREF = 'NgamMong'.freeze
  ICON_DIR = File.join(File.dirname(__FILE__), 'icons').freeze
  @errors = []

  # ------------------------------------------------------- log / Ruby Console
  # Nhật ký chỉ lưu vào bộ nhớ; in ra Ruby Console khi bấm nút Console hoặc khi có lỗi.
  # (puts liên tục khi Ruby Console đang mở làm SketchUp giật/đơ.)
  def self.log(msg, echo = false)
    line = "[HP Dogbone #{Time.now.strftime('%H:%M:%S')}] #{msg}"
    puts line if echo
    @errors << line
    @errors.shift if @errors.size > 300
  end

  def self.show_console
    SKETCHUP_CONSOLE.show if defined?(SKETCHUP_CONSOLE)
  rescue StandardError
    nil
  end

  def self.log_error(e, ctx = nil, popup = true)
    log("LỖI#{ctx ? " (#{ctx})" : ''}: #{e.class}: #{e.message}", true)
    (e.backtrace || []).first(12).each { |b| log("    #{b}", true) }
    show_console if popup
  end

  def self.console_report
    show_console
    puts "=== HP Dogbone v#{BUILD} - nhật ký ==="
    if @errors.empty?
      puts '(chưa có thông báo nào)'
    else
      @errors.each { |l| puts l }
    end
    puts '=== hết ==='
  end

  # ---------------------------------------------------------------- helpers
  def self.inst?(e)
    e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
  end

  def self.dot(a, b)
    a.x * b.x + a.y * b.y + a.z * b.z
  end

  def self.vscale(v, k)
    Geom::Vector3d.new(v.x * k, v.y * k, v.z * k)
  end

  def self.setting(key, default)
    Sketchup.read_default(PREF, key.to_s, default)
  end

  def self.save_setting(key, value)
    Sketchup.write_default(PREF, key.to_s, value)
  end

  def self.layer_for(model, name)
    n = name.to_s.strip
    n.empty? ? nil : model.layers.add(n)
  end

  def self.pname(inst)
    n = inst.name.to_s
    n = inst.definition.name.to_s if n.empty?
    n
  end

  def self.norm(str)
    str.to_s.unicode_normalize(:nfd).gsub(/\p{Mn}/, '').tr('đĐ', 'dD').downcase
  end

  def self.skip_words(str)
    str.to_s.split(/[,;]/).map { |w| norm(w.strip) }.reject(&:empty?)
  end

  def self.skip_hit?(inst, words)
    return false if words.nil? || words.empty?
    n = norm("#{inst.name} #{inst.definition.name}")
    words.any? { |w| n.include?(w) }
  end

  # ------------------------------------------- Panel: tấm + hệ trục tự nhận
  # T = pháp tuyến mặt lớn nhất (bề dày), L = cạnh dài nhất của mặt đó,
  # H = T x L. Không phụ thuộc trục X/Y/Z của model.
  class Panel
    attr_reader :inst, :tr, :key, :l, :h, :t, :lmin, :lmax, :hmin, :hmax,
                :tmin, :tmax, :sl, :sh, :st, :up_sign

    def self.build(inst, tr, key)
      ents  = inst.definition.entities
      faces = ents.grep(Sketchup::Face)
      return nil if faces.size < 4
      big = faces.max_by(&:area)
      t = big.normal.normalize
      cands = big.edges.select { |e| HpDogbone.dot(e.line[1].normalize, t).abs < 0.01 }
      lv = cands.empty? ? t.axes[0] : cands.max_by(&:length).line[1].normalize
      k  = HpDogbone.dot(lv, t)
      lv = Geom::Vector3d.new(lv.x - t.x * k, lv.y - t.y * k, lv.z - t.z * k).normalize
      hv = t.cross(lv).normalize
      verts = HpDogbone.safe_vertices(ents.grep(Sketchup::Edge)).map(&:position)
      return nil if verts.empty?
      lp = verts.map { |p| HpDogbone.dot(p, lv) }
      hp = verts.map { |p| HpDogbone.dot(p, hv) }
      tp = verts.map { |p| HpDogbone.dot(p, t) }
      new(inst, tr, key, lv, hv, t, lp.min, lp.max, hp.min, hp.max, tp.min, tp.max)
    end

    def initialize(inst, tr, key, l, h, t, lmin, lmax, hmin, hmax, tmin, tmax)
      @inst, @tr, @key, @l, @h, @t = inst, tr, key, l, h, t
      @lmin, @lmax, @hmin, @hmax, @tmin, @tmax = lmin, lmax, hmin, hmax, tmin, tmax
      @sl = [(tr * l).length, 1e-9].max
      @sh = [(tr * h).length, 1e-9].max
      @st = [(tr * t).length, 1e-9].max
      @up_sign = (tr * h).z >= -1e-9 ? 1 : -1
    end

    def pt3(lv, hv, tv)
      Geom::Point3d.new(@l.x * lv + @h.x * hv + @t.x * tv,
                        @l.y * lv + @h.y * hv + @t.y * tv,
                        @l.z * lv + @h.z * hv + @t.z * tv)
    end

    def wpt(lv, hv, tv)
      @tr * pt3(lv, hv, tv)
    end

    def wvec(v)
      (@tr * v).normalize
    end

    # ---- giá trị dùng lại nhiều lần khi dò tiếp xúc (tính 1 lần / tấm)
    def wl
      @wl ||= wvec(@l)
    end

    def wt
      @wt ||= wvec(@t)
    end

    def inv
      @inv ||= @tr.inverse
    end

    def center_w
      @center_w ||= wpt((@lmin + @lmax) / 2.0, (@hmin + @hmax) / 2.0, (@tmin + @tmax) / 2.0)
    end

    def end_corners(es)
      @end_corners ||= {}
      @end_corners[es] ||= begin
        lend = es > 0 ? @lmax : @lmin
        [[@hmin, @tmin], [@hmin, @tmax], [@hmax, @tmin], [@hmax, @tmax]].map { |hh, tt| wpt(lend, hh, tt) }
      end
    end

    def end_center(es)
      @end_center ||= {}
      @end_center[es] ||= wpt(es > 0 ? @lmax : @lmin, (@hmin + @hmax) / 2.0, (@tmin + @tmax) / 2.0)
    end

    # hộp bao trong tọa độ thế giới [minx, miny, minz, maxx, maxy, maxz]
    def wbox
      @wbox ||= begin
        ps = [@lmin, @lmax].product([@hmin, @hmax], [@tmin, @tmax]).map { |a, b, c| wpt(a, b, c) }
        [ps.map(&:x).min, ps.map(&:y).min, ps.map(&:z).min, ps.map(&:x).max, ps.map(&:y).max, ps.map(&:z).max]
      end
    end

    def near?(other, tol)
      a = wbox
      b = other.wbox
      (0..2).all? { |i| a[i] <= b[i + 3] + tol && b[i] <= a[i + 3] + tol }
    end

    # +1 nếu chiều +L của tấm hướng sang PHẢI màn hình (theo camera hiện tại), -1 nếu sang trái
    def right_sign
      @right_sign ||= begin
        cam = Sketchup.active_model.active_view.camera
        HpDogbone.dot(wl, cam.xaxis) >= -1e-6 ? 1 : -1
      end
    end

    def horizontal?
      wt.z.abs > 0.9
    end

    # mặt dày (tmax/tmin) quay ra phía ngoài cụm (xa tâm cụm)
    def outer_t(centroid)
      HpDogbone.dot(wt, center_w - centroid) >= 0 ? @tmax : @tmin
    end

    def orig_hash
      { 'l' => @l.to_a, 'h' => @h.to_a, 't' => @t.to_a,
        'lmin' => @lmin, 'lmax' => @lmax, 'hmin' => @hmin, 'hmax' => @hmax,
        'tmin' => @tmin, 'tmax' => @tmax }
    end
  end

  # ------------------------------------------------- thu thập các tấm (leaf)
  def self.collect_leaves(model, items, include_hidden = false, skip = [])
    out = []
    base = model.edit_transform
    items.each do |e|
      next unless inst?(e)
      walk(e, base * e.transformation, 'root', out, include_hidden, 0, skip, [])
    end
    out
  end

  def self.walk(inst, tr, key, out, inc, depth, skip, anc)
    return if depth > 12
    return if !inc && (inst.hidden? || (inst.layer && !inst.layer.visible?))
    if skip_hit?(inst, skip)
      log("Bỏ qua '#{pname(inst)}' (khớp danh sách tên bỏ qua)")
      return
    end
    ents = inst.definition.entities
    if ents.grep(Sketchup::Face).size >= 4
      out << { inst: inst, tr: tr, key: key, anc: anc }
    else
      ckey = "#{inst.entityID}:#{tr.to_a.map { |v| v.round(3) }.join(',')}"
      sub = anc + [inst]
      ents.each { |k| walk(k, tr * k.transformation, ckey, out, inc, depth + 1, skip, sub) if inst?(k) }
    end
  end

  # ------------------------------------------- lọc chi tiết hộp ngăn kéo
  # Tấm ABF/Fuji có fuji_dict.sheet_type (FRONT_DRAWER, ENDL_DRAWER...). Tấm không có mã này thì
  # nhận theo tên tấm hoặc tên group/component cha chứa "ngăn kéo", "hộc kéo", "drawer".
  DRAWER_TYPES = %w[FRONT_DRAWER BACK_DRAWER ENDL_DRAWER ENDR_DRAWER BOTTOM_DRAWER].freeze
  DRAWER_NAME = /ngan keo|hoc keo|drawer/.freeze

  def self.sheet_type(inst)
    v = inst.get_attribute('fuji_dict', 'sheet_type') || inst.definition.get_attribute('fuji_dict', 'sheet_type')
    v.to_s.strip.upcase
  end

  def self.drawer_part?(leaf)
    st = sheet_type(leaf[:inst])
    return DRAWER_TYPES.include?(st) unless st.empty?
    (leaf[:anc] + [leaf[:inst]]).any? { |i| norm("#{i.name} #{i.definition.name}") =~ DRAWER_NAME }
  end

  # ------------------------------------------------------ phát hiện tiếp xúc
  # Đầu tấm A (theo chiều dài L) áp sát mặt dày của tấm B -> A có mộng, B có ngàm
  def self.contact(a, es, b, tol)
    bax = b.wt
    return nil if dot(a.wl, bax).abs < 0.999
    corners = a.end_corners(es)
    endc = a.end_center(es)
    ac = a.center_w
    inv = b.inv
    best = nil
    [[b.tmax, 1], [b.tmin, -1]].each do |bt, sg|
      n  = vscale(bax, sg)
      pp = b.wpt((b.lmin + b.lmax) / 2.0, (b.hmin + b.hmax) / 2.0, bt)
      next unless corners.all? { |c| dot(c - pp, n).abs <= tol }
      next unless dot(ac - endc, n) > tol
      pls = corners.map { |c| inv * c }
      ls = pls.map { |q| dot(q, b.l) }
      hs = pls.map { |q| dot(q, b.h) }
      ol = [ls.max, b.lmax].min - [ls.min, b.lmin].max
      oh = [hs.max, b.hmax].min - [hs.min, b.hmin].max
      next if ol <= 0 || oh <= 0
      area_a = (ls.max - ls.min) * (hs.max - hs.min)
      ratio = area_a > 1e-9 ? ol * oh / area_a : 0
      next if ratio < 0.3
      best = { bt: bt, ratio: ratio } if best.nil? || ratio > best[:ratio]
    end
    best
  end

  # --------------------------------------------------------------- feature spec
  def self.tenon_spec(a, es, prm, cen)
    plen = prm['len'].mm / a.sl
    tt = a.tmax - a.tmin
    raise 'Chiều dài mộng phải > 0' if plen <= 0
    # 'straight' = mộng chữ nhật; 'dogbone' = khoét bán nguyệt ở 2 chân mộng.
    # Thông số cũ (chưa có 'style') giữ kiểu thẳng như các bản trước.
    style = prm['style'].to_s == 'dogbone' ? 'dogbone' : 'straight'
    d_mm = (prm['cutter_d'] || 6.0).to_f
    k_mm = (prm['relief'] || 6.0).to_f
    segs = [[(prm['segs'] || 12).to_i, 2].max, 48].min
    if style == 'dogbone'
      raise 'Kiểu mộng dogbone cần "Đường kính dao" > 0.' if d_mm <= 0
      if k_mm < d_mm
        log("Đường khử dao #{k_mm} < đường kính dao #{d_mm}: dùng #{d_mm} mm")
        k_mm = d_mm
      end
      raise "#{pname(a.inst)}: chiều sâu mộng (#{prm['len']} mm) phải >= đường khử dao (#{k_mm} mm)" if prm['len'] < k_mm
    end
    r_mm = d_mm / 2.0
    mu = prm['m_up'].mm / a.sh
    md = prm['m_down'].mm / a.sh
    if a.up_sign > 0
      h1 = a.hmin + md
      h2 = a.hmax - mu
    else
      h1 = a.hmin + mu
      h2 = a.hmax - md
    end
    raise "#{pname(a.inst)}: cách mép trên/dưới quá lớn so với chiều cao tấm" if h2 - h1 <= 1e-6
    if style == 'dogbone' && (h2 - h1) * a.sh < 2.5 * d_mm.mm
      raise "#{pname(a.inst)}: chiều cao mộng quá nhỏ so với đường kính dao #{d_mm} mm"
    end

    out_t = a.outer_t(cen)
    in_t  = out_t == a.tmax ? a.tmin : a.tmax
    flush = lambda do |ft|
      ft == a.tmax ? [ft - tt, ft] : [ft, ft + tt]
    end
    case prm['side']
    when 'in'
      plane = in_t
      t1, t2 = flush.call(in_t)
      tag = prm['tag_in']
    when 'center'
      mid = (a.tmin + a.tmax) / 2.0
      plane = out_t
      t1, t2 = mid - tt / 2.0, mid + tt / 2.0
      tag = prm['tag_in']
    else
      plane = out_t
      t1, t2 = flush.call(out_t)
      tag = prm['tag_out']
    end
    eu = prm['l_ext_up'].mm / a.sh
    ed = prm['l_ext_down'].mm / a.sh
    if a.up_sign > 0
      oh1 = h1 - ed
      oh2 = h2 + eu
    else
      oh1 = h1 - eu
      oh2 = h2 + ed
    end
    { type: 'tenon', es: es, h1: h1, h2: h2, t1: t1, t2: t2, tt: tt, plen: plen, tplane: plane,
      oh1: oh1, oh2: oh2, tag: tag.to_s, side: prm['side'].to_s,
      out_sign: (out_t == a.tmax ? 1 : -1), style: style,
      radl: r_mm.mm / a.sl, radh: r_mm.mm / a.sh, coff: (k_mm - r_mm).mm / a.sl, segs: segs,
      lext_l: (prm['l_ext_left'] || 0.0).to_f.mm / a.sl, lext_r: (prm['l_ext_right'] || 0.0).to_f.mm / a.sl,
      rsign: a.right_sign }
  end

  # Xác định mộng âm thuộc đầu TRƯỚC hay SAU của tấm B:
  # ưu tiên theo tên tấm mộng ("trước"/"sau"), nếu không có thì đầu gần camera = trước.
  def self.joint_role(a, b, eb)
    na = norm(pname(a.inst))
    return :front if na =~ /truoc|front/
    return :back if na =~ /\bsau\b|back|rear/
    eye = Sketchup.active_model.active_view.camera.eye
    hm = (b.hmin + b.hmax) / 2.0
    tm = (b.tmin + b.tmax) / 2.0
    this_end = b.wpt(eb > 0 ? b.lmax : b.lmin, hm, tm)
    other_end = b.wpt(eb > 0 ? b.lmin : b.lmax, hm, tm)
    this_end.distance(eye) <= other_end.distance(eye) ? :front : :back
  end

  # Layer mộng âm (face): cao = cao mộng dương (+ nới rộng trên/dưới),
  # rộng = độ rộng nhập vào, vị trí = cách mép trước (đầu trước) / cách mép sau (đầu sau).
  def self.mortise_spec(b, a, ts, bt, prm, cen_b)
    lend = ts[:es] > 0 ? a.lmax : a.lmin
    cs = [[ts[:h1], ts[:t1]], [ts[:h1], ts[:t2]], [ts[:h2], ts[:t1]], [ts[:h2], ts[:t2]]]
         .map { |hh, tt| a.wpt(lend, hh, tt) }
    inv = b.tr.inverse
    pls = cs.map { |c| inv * c }
    ls = pls.map { |q| dot(q, b.l) }
    hs = pls.map { |q| dot(q, b.h) }
    h1, h2 = hs.min, hs.max
    lc = (ls.min + ls.max) / 2.0
    eb = lc < (b.lmin + b.lmax) / 2.0 ? -1 : 1
    role = joint_role(a, b, eb)
    dist_mm = role == :front ? prm['d_front'] : prm['d_back']
    w = prm['slot_w'] > 0 ? prm['slot_w'].mm / b.sl : (ls.max - ls.min)
    if dist_mm > 0
      d = dist_mm.mm / b.sl
      if eb < 0
        l1 = b.lmin + d
        l2 = l1 + w
      else
        l2 = b.lmax - d
        l1 = l2 - w
      end
    else
      l1 = lc - w / 2.0
      l2 = lc + w / 2.0
    end
    eu = prm['e_up'].mm / b.sh
    ed = prm['e_down'].mm / b.sh
    if b.up_sign > 0
      h2 += eu
      h1 -= ed
    else
      h1 -= eu
      h2 += ed
    end
    el = (prm['e_left'] || 0.0).to_f.mm / b.sl
    er = (prm['e_right'] || 0.0).to_f.mm / b.sl
    if b.right_sign > 0
      l2 += er
      l1 -= el
    else
      l1 -= er
      l2 += el
    end
    l1 = [l1, b.lmin].max
    l2 = [l2, b.lmax].min
    h1 = [h1, b.hmin].max
    h2 = [h2, b.hmax].min
    if l2 - l1 <= 1e-6 || h2 - h1 <= 1e-6
      log("Bỏ qua layer ngàm trên '#{pname(b.inst)}': nằm ngoài tấm")
      return nil
    end
    log("  ngàm '#{pname(b.inst)}': đầu #{role == :front ? 'TRƯỚC' : 'SAU'}, " \
        "rộng #{((l2 - l1) * b.sl).to_mm.round(2)} mm" \
        "#{dist_mm > 0 ? ", cách mép #{dist_mm} mm" : ' (giữ vị trí mộng)'}")
    cs_sign = bt == b.tmax ? 1 : -1
    nw = vscale(b.wvec(b.t), cs_sign)
    facec = b.wpt((b.lmin + b.lmax) / 2.0, (b.hmin + b.hmax) / 2.0, bt)
    inner = dot(nw, cen_b - facec) > 0
    { type: 'mortise', l1: l1, l2: l2, h1: h1, h2: h2, tcut: bt, cut_sign: cs_sign,
      tag: (inner ? prm['slot_tag_in'] : prm['slot_tag_out']).to_s }
  end

  # ------------------------------------------------------ dựng hình học
  # group chứa MỘT mặt (face) nằm trong tag riêng -> layer dạng face
  # Layer = group chứa đúng MỘT face chữ nhật (4 cạnh), gán tag riêng.
  # Kích thước chỉ lấy từ chiều sâu/cao mộng hoặc độ rộng/vị trí mộng âm,
  # KHÔNG phụ thuộc đường kính dao, đường khử dao hay segments.
  def self.face_group(model, pn, ents, name, kind, tag, plane_t, lh_pts)
    pts = lh_pts.map { |lv, hv| pn.pt3(lv, hv, plane_t) }
    g = ents.add_group
    g.name = name
    layer = layer_for(model, tag)
    g.layer = layer if layer
    g.set_attribute(DICT, 'feature', kind)
    f = g.entities.add_face(pts)
    raise "Không tạo được face layer '#{name}' trên '#{pname(pn.inst)}'" unless f
    ls = lh_pts.map { |q| q[0] }
    hs = lh_pts.map { |q| q[1] }
    log("  layer '#{name}' [#{tag}] trên '#{pname(pn.inst)}': #{((ls.max - ls.min) * pn.sl).to_mm.round(2)} x " \
        "#{((hs.max - hs.min) * pn.sh).to_mm.round(2)} mm, #{g.entities.grep(Sketchup::Face).size} face, " \
        "#{g.entities.grep(Sketchup::Edge).size} cạnh (chữ nhật thuần, không có bán kính)")
    g
  end

  def self.add_checked_face(ents, pts, expected, what)
    face = ents.add_face(pts)
    raise "Không tạo được mặt cho #{what}" unless face
    if (face.area - expected).abs > expected * 0.02
      raise "Mặt tạo ra không khớp cho #{what} (hình học tấm không phải khối hộp sạch?)"
    end
    face
  end

  # Dogbone/khử dao ở chân mộng: nửa hình tròn đường kính = đường kính dao, tâm nằm trên mép mộng,
  # cách mặt đầu tấm `coff` (= đường khử dao - bán kính) về phía đầu mộng; cung ăn vào thân mộng.
  # Trả về các điểm [l,h] từ phía gốc mộng ra phía đầu mộng; hai đầu nằm trên mép mộng (edge_h).
  def self.scallop_pts(lend, es, edge_h, dirh_in, rl, rh, coff, n)
    lc = lend + es * coff
    pts = (0..n).map do |i|
      th = Math::PI - Math::PI * i / n.to_f
      [lc + es * rl * Math.cos(th), edge_h + dirh_in * rh * Math.sin(th)]
    end
    pts[0][1] = edge_h
    pts[-1][1] = edge_h
    pts
  end

  def self.poly_area(pts)
    sum = 0.0
    pts.each_index do |i|
      x1, y1 = pts[i]
      x2, y2 = pts[(i + 1) % pts.size]
      sum += x1 * y2 - x2 * y1
    end
    (sum / 2.0).abs
  end

  # Cắt xuyên suốt bề dày theo đa giác [l,h] vẽ trên mặt t=face_t. Trả về thể tích (local).
  def self.cut_polygon(pn, ents, lh_pts, face_t, depth, what)
    pts = lh_pts.map { |lv, hv| pn.pt3(lv, hv, face_t) }
    area = poly_area(lh_pts)
    face = add_checked_face(ents, pts, area, what)
    inward = vscale(pn.t, face_t >= (pn.tmin + pn.tmax) / 2.0 ? -1 : 1)
    face.pushpull(dot(face.normal, inward) > 0 ? depth : -depth)
    area * depth
  end

  # Mộng dương = phần nhô thêm ở đầu tấm: chiều dài tấm TĂNG thêm đúng `chiều sâu mộng`,
  # cao = từ (mép dưới + cách dưới) đến (mép trên - cách trên), nguyên bề dày tấm.
  # Kiểu 'dogbone': thêm 2 vết khoét tròn ở chân mộng (như gia công CNC).
  # Trả về thể tích (đơn vị local) tăng thêm (đã trừ phần khoét).
  def self.add_tenon(pn, ents, s)
    lend = s[:es] > 0 ? pn.lmax : pn.lmin
    full_t = pn.tmax - pn.tmin
    what = "mộng của '#{pname(pn.inst)}'"
    pts = [pn.pt3(lend, s[:h1], pn.tmin), pn.pt3(lend, s[:h2], pn.tmin),
           pn.pt3(lend, s[:h2], pn.tmax), pn.pt3(lend, s[:h1], pn.tmax)]
    face = add_checked_face(ents, pts, (s[:h2] - s[:h1]) * full_t, what)
    face.pushpull(dot(face.normal, pn.l) * s[:es] > 0 ? s[:plen] : -s[:plen])
    vol = (s[:h2] - s[:h1]) * full_t * s[:plen]
    vol
  end

  # Layer (face) trùng vị trí mộng: rộng = chiều sâu mộng, cao = cao mộng (+ nới rộng)
  def self.layer_tenon(model, pn, ents, s)
    lend = s[:es] > 0 ? pn.lmax : pn.lmin
    le = lend + s[:es] * s[:plen]
    lo, hi = [lend, le].minmax
    if s[:rsign] > 0
      hi += s[:lext_r]
      lo -= s[:lext_l]
    else
      lo -= s[:lext_r]
      hi += s[:lext_l]
    end
    rect = [[lo, s[:oh1]], [hi, s[:oh1]], [hi, s[:oh2]], [lo, s[:oh2]]]
    face_group(model, pn, ents, "Mong_layer_#{s[:es] > 0 ? 'D2' : 'D1'}", 'tenon', s[:tag], s[:tplane], rect)
  end

  def self.apply_mortise(model, pn, ents, s, _prm)
    rect = [[s[:l1], s[:h1]], [s[:l2], s[:h1]], [s[:l2], s[:h2]], [s[:l1], s[:h2]]]
    face_group(model, pn, ents, 'Ngam_layer', 'mortise', s[:tag], s[:tcut], rect)
  end

  # ---- thống kê hình học để kiểm tra / chẩn đoán
  def self.safe_vertices(edges)
    edges.select(&:valid?).flat_map { |e| [e.start, e.end] }.compact.select(&:valid?).uniq
  end

  def self.def_stats(defn)
    ents = defn.entities
    faces = ents.grep(Sketchup::Face).select(&:valid?)
    edges = ents.grep(Sketchup::Edge).select(&:valid?)
    pts = safe_vertices(edges).map(&:position)
    bb = if pts.empty?
           [0.0] * 6
         else
           [pts.map(&:x).min, pts.map(&:y).min, pts.map(&:z).min, pts.map(&:x).max, pts.map(&:y).max, pts.map(&:z).max]
         end
    # .to_f: toạ độ SketchUp là Length, JSON ghi Length thành chữ ("608mm") chứ không phải số
    { 'f' => faces.size, 'e' => edges.size, 'a' => faces.sum(&:area).to_f, 'bb' => bb.map(&:to_f) }
  end

  # Số đọc lại từ thông số đã lưu. Bản <= 2.12.5 lưu khung bao kiểu Length nên JSON giữ dạng chữ:
  # "608mm", "~ 608mm", "1' 11 15/16\"" ... -> đổi về inch; không đọc được thì nil.
  def self.num(v)
    return v.to_f if v.is_a?(Numeric)
    s = v.to_s.strip.sub(/\A~\s*/, '')
    return nil if s.empty?
    s.respond_to?(:to_l) ? s.to_l.to_f : Float(s)
  rescue StandardError
    nil
  end

  def self.stats_str(st)
    "#{st['f']} mặt, #{st['e']} cạnh, diện tích #{st['a'].round(3)}"
  end

  def self.same_stats?(a, b)
    a['f'] == b['f'] && (a['a'] - b['a']).abs <= a['a'] * 0.001 + 1e-6
  end

  # Xóa definition sao lưu (kể cả các instance giữ chỗ) - dùng khi lỗi hoặc khi khôi phục xong
  def self.drop_backup(model, bk)
    return unless bk
    (bk.instances rescue []).each { |i| i.erase! if i.valid? }
    model.definitions.remove(bk)
  rescue StandardError => e
    log("Không xóa được bản sao lưu '#{bk.name}': #{e.message}")
  end

  # Sao lưu hình học gốc của tấm vào một definition riêng nằm NGOÀI tấm.
  # Cách chính: tạo definition rỗng, nhét 1 instance của tấm vào rồi explode -> bản sao độc lập,
  # tấm gốc không bị đụng tới. Không bao giờ xóa instance cuối cùng của definition sao lưu.
  def self.make_backup(model, inst, defn)
    st0 = def_stats(defn)
    vol0 = begin
      inst.volume
    rescue StandardError
      0.0
    end
    raise "Tấm '#{pname(inst)}' không có hình học để sao lưu" if st0['f'].zero?
    bk = model.definitions.add("NM_BK_#{defn.entityID}_#{Time.now.to_i}")
    path = 'copy+explode'
    begin
      tmp = bk.entities.add_instance(defn, Geom::Transformation.new)
      tmp.explode
      bk.entities.to_a.select { |e| e.valid? && inst?(e) }.each(&:erase!)
    rescue StandardError => e
      log("Sao lưu cách 1 lỗi (#{e.class}: #{e.message}) -> thử cách 2")
      drop_backup(model, bk)
      bk = nil
    end
    bkst = bk ? def_stats(bk) : nil
    unless bk && same_stats?(st0, bkst)
      log("Sao lưu cách 1 không khớp (bản lưu: #{bkst ? stats_str(bkst) : 'không có'}) -> thử cách 2") if bk
      drop_backup(model, bk) if bk
      bk = backup_by_group(model, inst, defn)
      path = 'group+holder'
      bkst = def_stats(bk)
      st1 = def_stats(defn)
      unless same_stats?(st0, bkst) && same_stats?(st0, st1)
        drop_backup(model, bk)
        raise "Sao lưu tấm '#{pname(inst)}' không thành công (gốc: #{stats_str(st0)}; bản lưu: #{stats_str(bkst)}; " \
              "tấm sau sao lưu: #{stats_str(st1)}). Không sửa gì thêm trên tấm này."
      end
    end
    log("Sao lưu '#{pname(inst)}' [#{path}]: gốc [#{stats_str(st0)}] = bản lưu [#{stats_str(bkst)}]")
    defn.set_attribute(DICT, 'bk', bk.name)
    defn.set_attribute(DICT, 'stats', JSON.generate(st0))
    { st: st0, vol: vol0 }
  end

  # Cách dự phòng: gói hình học thành component, sao chép bằng explode, và GIỮ một instance ẩn
  # trong group NM_BACKUP ở gốc model để definition không bị mất.
  def self.backup_by_group(model, _inst, defn)
    ents = defn.entities
    geo = ents.grep(Sketchup::Face) + ents.grep(Sketchup::Edge)
    g = ents.add_group(geo)
    comp = g.to_component
    bk = comp.definition
    bk.name = "NM_BK_#{defn.entityID}_#{Time.now.to_i}"
    holder = model.entities.grep(Sketchup::Group).find { |x| x.name == 'NM_BACKUP' }
    unless holder
      holder = model.entities.add_group
      holder.name = 'NM_BACKUP'
      holder.entities.add_cpoint(Geom::Point3d.new(0, 0, 0))
    end
    holder.entities.add_instance(bk, Geom::Transformation.new)
    ents.add_instance(bk, Geom::Transformation.new).explode
    comp.erase!
    holder.visible = false
    bk
  end

  # Làm mềm (soft + smooth) các cạnh giữa các mặt cung nhỏ để cung ít đoạn vẫn nhìn tròn, không hiện đường.
  def self.smooth_arc_edges(pn, defn)
    defn.entities.grep(Sketchup::Edge).each do |e|
      next unless e.valid? && e.faces.size == 2
      next unless dot(e.line[1].normalize, pn.t).abs > 0.999
      n1 = e.faces[0].normal
      n2 = e.faces[1].normal
      next unless dot(n1, n2) > 0.45 && dot(n1, n2) < 0.9999
      e.soft = true
      e.smooth = true
    end
  rescue StandardError => e
    log("Làm mềm cạnh cung lỗi (bỏ qua): #{e.message}")
  end

  def self.axis_extents(defn, pn)
    pts = safe_vertices(defn.entities.grep(Sketchup::Edge)).map(&:position)
    lp = pts.map { |q| dot(q, pn.l) }
    hp = pts.map { |q| dot(q, pn.h) }
    tp = pts.map { |q| dot(q, pn.t) }
    [lp.min, lp.max, hp.min, hp.max, tp.min, tp.max]
  end

  # ---- Mộng kiểu dogbone: dựng lại tấm bằng một đa giác (có cung tròn) rồi kéo lên bề dày.
  # Cách này luôn cho khối kín (manifold), không dùng thao tác cắt giao nhau.
  def self.end_up_points(lend, es, spec, hmin, hmax)
    return [[lend, hmin], [lend, hmax]] if spec.nil?
    h1 = spec[:h1]
    h2 = spec[:h2]
    tip = lend + es * spec[:plen]
    rl = spec[:radl]
    rh = spec[:radh]
    coff = spec[:coff]
    narc = spec[:segs]
    pts = [[lend, hmin]]
    if h1 > hmin + 1e-6
      pts << [lend, h1]
      pts.concat(scallop_pts(lend, es, h1, 1, rl, rh, coff, narc))
      pts << [tip, h1]
    else
      pts << [tip, hmin]
    end
    if h2 < hmax - 1e-6
      pts << [tip, h2]
      pts.concat(scallop_pts(lend, es, h2, -1, rl, rh, coff, narc).reverse)
      pts << [lend, h2]
      pts << [lend, hmax]
    else
      pts << [tip, hmax]
      pts << [lend, hmax]
    end
    pts
  end

  def self.tenon_outline(pn, tenons)
    right = tenons.find { |t| t[:es] > 0 }
    left = tenons.find { |t| t[:es] < 0 }
    pts = end_up_points(pn.lmax, 1, right, pn.hmin, pn.hmax) +
          end_up_points(pn.lmin, -1, left, pn.hmin, pn.hmax).reverse
    out = []
    pts.each do |q|
      out << q if out.empty? || (out.last[0] - q[0]).abs > 1e-9 || (out.last[1] - q[1]).abs > 1e-9
    end
    out.pop if out.size > 1 && (out.first[0] - out.last[0]).abs <= 1e-9 && (out.first[1] - out.last[1]).abs <= 1e-9
    out
  end

  def self.snapshot_faces(defn)
    defn.entities.grep(Sketchup::Face).select(&:valid?).map do |f|
      n = f.normal
      pos = f.vertices.first.position
      d = { n: n, off: dot(pos, n), mat: f.material, bmat: f.back_material, uvf: nil }
      begin
        if f.material && f.material.texture
          uvh = f.get_UVHelper(true, false)
          pairs = []
          f.vertices.first(4).each do |v|
            uvq = uvh.get_front_UVQ(v.position)
            next if uvq.z.abs < 1e-9
            pairs << v.position << Geom::Point3d.new(uvq.x / uvq.z, uvq.y / uvq.z, 1.0)
          end
          d[:uvf] = pairs if pairs.size >= 4
        end
      rescue StandardError => e
        log("Không đọc được UV texture: #{e.message}")
      end
      d
    end
  end

  def self.apply_snapshot_materials(pn, defn, snaps)
    endsn = snaps.find { |sn| dot(sn[:n], pn.l).abs > 0.999 && (sn[:mat] || sn[:bmat]) } ||
            snaps.find { |sn| sn[:mat] || sn[:bmat] }
    defn.entities.grep(Sketchup::Face).each do |nf|
      n = nf.normal
      pos = nf.vertices.first.position
      m = snaps.find do |sn|
        dot(n, sn[:n]).abs > 0.9999 && (dot(pos, sn[:n]) - sn[:off]).abs < 0.002
      end
      begin
        if m
          flip = dot(n, m[:n]) < 0
          nf.material = flip ? m[:bmat] : m[:mat]
          nf.back_material = flip ? m[:mat] : m[:bmat]
          if m[:uvf] && m[:mat]
            nf.position_material(m[:mat], m[:uvf], !flip)
          end
        elsif endsn
          nf.material = endsn[:mat] || endsn[:bmat]
          nf.back_material = endsn[:mat] || endsn[:bmat]
        end
      rescue StandardError => e
        log("Gán material/UV cho mặt lỗi (bỏ qua): #{e.message}")
      end
    end
  end

  def self.rebuild_extrude(pn, defn, poly)
    ents = defn.entities
    full_t = pn.tmax - pn.tmin
    snaps = snapshot_faces(defn)
    faces = ents.grep(Sketchup::Face).select(&:valid?)
    ents.erase_entities(faces) unless faces.empty?
    edges = ents.grep(Sketchup::Edge).select(&:valid?)
    ents.erase_entities(edges) unless edges.empty?
    pts = poly.map { |lv, hv| pn.pt3(lv, hv, pn.tmin) }
    face = ents.add_face(pts)
    raise "Không dựng được biên dạng mộng dogbone cho '#{pname(pn.inst)}'" unless face
    if (face.area - poly_area(poly)).abs > poly_area(poly) * 0.01
      raise "Biên dạng mộng dogbone của '#{pname(pn.inst)}' không hợp lệ (diện tích #{face.area.round(3)} khác #{poly_area(poly).round(3)})"
    end
    face.pushpull(dot(face.normal, pn.t) > 0 ? full_t : -full_t)
    apply_snapshot_materials(pn, defn, snaps)
  end

  # Khối đùn từ biên dạng `poly` phải kín (mỗi cạnh đúng 2 mặt) và đúng tổng diện tích bề mặt.
  # Chỉ xét face/edge trực tiếp của tấm, bỏ qua group/component lồng bên trong.
  def self.check_extrude(pn, defn, poly, full_t)
    ents = defn.entities
    faces = ents.grep(Sketchup::Face).select(&:valid?)
    open_edges = ents.grep(Sketchup::Edge).count { |e| e.valid? && e.faces.size != 2 }
    perim = poly.each_index.sum do |i|
      a = poly[i]
      b = poly[(i + 1) % poly.size]
      Math.hypot(b[0] - a[0], b[1] - a[1])
    end
    want = 2 * poly_area(poly) + perim * full_t
    got = faces.sum(&:area)
    log("  kiểm tra khối dogbone: #{faces.size} mặt, cạnh hở #{open_edges}, diện tích #{got.round(3)} / kỳ vọng #{want.round(3)}")
    if open_edges > 0
      raise "Tấm '#{pname(pn.inst)}': mộng dogbone tạo ra không kín (#{open_edges} cạnh không nối đúng 2 mặt)."
    end
    return if (got - want).abs <= want * 0.01 + 1e-4
    raise "Tấm '#{pname(pn.inst)}': mộng dogbone tạo ra sai kích thước (diện tích #{got.round(3)}, kỳ vọng #{want.round(3)})."
  end

  def self.inst_volume(inst)
    inst.volume
  rescue StandardError
    0.0
  end

  def self.apply_features(model, pn, defn, specs, prm)
    return if specs.empty?
    tenons = specs.select { |s| s[:type] == 'tenon' }
    unless tenons.empty?
      before = make_backup(model, pn.inst, defn)
      dog = tenons.any? { |s| s[:style] == 'dogbone' }
      full_t = pn.tmax - pn.tmin
      scale3 = pn.sl * pn.sh * pn.st
      added = 0.0
      poly = nil
      if dog && before[:st]['f'] != 6
        log("Tấm '#{pname(pn.inst)}' có #{before[:st]['f']} mặt (không phải khối hộp 6 mặt) - dùng mộng thẳng cho tấm này.", true)
        dog = false
      end
      if dog
        poly = tenon_outline(pn, tenons)
        rebuild_extrude(pn, defn, poly)
        smooth_arc_edges(pn, defn)
      else
        tenons.each { |s| added += add_tenon(pn, defn.entities, s) }
      end
      st = def_stats(defn)
      plen = tenons.first[:plen]
      want = [pn.lmin - (tenons.any? { |s| s[:es] < 0 } ? plen : 0),
              pn.lmax + (tenons.any? { |s| s[:es] > 0 } ? plen : 0),
              pn.hmin, pn.hmax, pn.tmin, pn.tmax]
      got_ext = axis_extents(defn, pn)
      log("Thêm mộng#{dog ? ' dogbone' : ''} '#{pname(pn.inst)}': [#{stats_str(before[:st])}] -> [#{stats_str(st)}]")
      if want.each_index.any? { |i| (want[i] - got_ext[i]).abs > 0.002 }
        raise "Tấm '#{pname(pn.inst)}': kích thước sau khi thêm mộng không đúng " \
              "(mong đợi #{want.map { |v| v.round(3) }}, thực tế #{got_ext.map { |v| v.round(3) }}). Hình dạng gốc được giữ lại."
      end
      after = dog ? nil : inst_volume(pn.inst)
      if dog
        # Không dùng inst.volume: tấm ABF/dynamic component có group lồng bên trong
        # nên SketchUp không coi là Solid và luôn trả -1. Tự kiểm tra hình học thô của tấm.
        check_extrude(pn, defn, poly, full_t)
      elsif before[:vol].to_f > 0
        expected = added * scale3
        got = after - before[:vol]
        log("  thể tích: trước #{before[:vol].round(3)}, sau #{after.round(3)}, thêm #{got.round(3)}, kỳ vọng #{expected.round(3)}")
        if after <= 0 || (got - expected).abs > expected * 0.05 + 1e-4
          raise "Tấm '#{pname(pn.inst)}': thể tích sau khi thêm mộng không đúng (thêm #{got.round(3)}, kỳ vọng #{expected.round(3)})."
        end
      else
        log("  (tấm '#{pname(pn.inst)}' không phải solid kín - bỏ qua kiểm tra thể tích)")
      end
    end
    ents = defn.entities
    after_stats = tenons.empty? ? nil : def_stats(defn)
    specs.each do |s|
      s[:type] == 'tenon' ? layer_tenon(model, pn, ents, s) : apply_mortise(model, pn, ents, s, prm)
    end
    defn.set_attribute(DICT, 'stats_after', JSON.generate(after_stats)) if after_stats
    defn.set_attribute(DICT, 'params', JSON.generate(prm))
    defn.set_attribute(DICT, 'version', BUILD)
  end

  # Tấm đã bị sửa hình học bên trong sau khi tạo liên kết?
  # Tấm bị plugin khác (OneClick...) dựng lại hoặc đổi kích thước sau khi tạo mộng: khung bao hiện tại
  # khác khung bao lúc vừa tạo mộng xong -> mộng cũ đã mất, bản sao lưu đã cũ (khôi phục sẽ trả về kích thước cũ).
  def self.rebuilt_externally?(defn)
    dict = defn.attribute_dictionary(DICT)
    return false unless dict && dict['stats_after']
    after = JSON.parse(dict['stats_after'])
    now = def_stats(defn)
    raw = after['bb']
    bb_after = raw.is_a?(Array) && raw.size == 6 ? raw.map { |v| num(v) } : nil
    # Khung bao cũ không đọc được: hình khác lúc vừa tạo mộng thì coi như bị dựng lại
    # (giữ hình hiện tại an toàn hơn là trả tấm về bản sao lưu với kích thước cũ).
    return !same_stats?(after, now) if bb_after.nil? || bb_after.include?(nil)
    # Lưu dạng chữ bị làm tròn theo độ chính xác hiển thị của model -> nới sai số lên 1 mm
    tol = raw.any? { |v| v.is_a?(String) } ? 1.0.mm : 0.002
    bb_after.each_index.any? { |i| (bb_after[i] - now['bb'][i]).abs > tol }
  rescue StandardError => e
    log("Không đọc được thông số mộng đã lưu của '#{defn.name}': #{e.message} - coi như tấm đã bị dựng lại.")
    true
  end

  def self.modified_defs(defs)
    defs.select do |d|
      dict = d.attribute_dictionary(DICT)
      next false unless dict && dict['stats_after']
      next false if rebuilt_externally?(d)
      !same_stats?(JSON.parse(dict['stats_after']), def_stats(d))
    end
  end

  def self.confirm_modified(defs)
    mods = modified_defs(defs)
    return true if mods.empty?
    names = mods.first(6).map { |d| d.name.to_s.empty? ? "##{d.entityID}" : d.name }.join(', ')
    log("Phát hiện #{mods.size} tấm bị sửa hình học bên trong sau khi tạo liên kết: #{names}")
    UI.messagebox("#{mods.size} tấm đã bị SỬA HÌNH HỌC bên trong sau khi tạo liên kết (#{names}).\n\n" \
                  "Tiếp tục sẽ đặt các tấm này về HÌNH GỐC lúc tạo liên kết (mất chỉnh sửa/kích thước đã đổi bên trong).\n" \
                  "Nếu bạn đổi kích thước bằng công cụ Scale (co giãn group) thì không bị ảnh hưởng.\n\n" \
                  'Tiếp tục?', MB_YESNO) == IDYES
  end

  # ------------------------------------------------ KHÔI PHỤC biên dạng tấm
  # Bản mới: mộng/ngàm/layer đều là group riêng -> khôi phục = xóa các group đó,
  # hình học gốc của tấm không bị đụng tới.
  def self.restore_definition(model, defn)
    d = defn.attribute_dictionary(DICT)
    ents = defn.entities
    gs = ents.grep(Sketchup::Group).select { |g| g.valid? && g.get_attribute(DICT, 'feature') }
    n = gs.size
    gs.each { |g| g.erase! if g.valid? }
    if d && d['bk'] && rebuilt_externally?(defn)
      log("'#{defn.name}' đã bị dựng lại / đổi kích thước sau khi tạo mộng (OneClick...): giữ hình hiện tại, bỏ bản sao lưu cũ.")
      bk = model.definitions[d['bk']]
      drop_backup(model, bk) if bk
      defn.delete_attribute(DICT)
      return n
    end
    if d && d['bk']
      bk = model.definitions[d['bk']]
      st0 = d['stats'] ? JSON.parse(d['stats']) : nil
      if bk.nil?
        log("Không tìm thấy bản sao lưu '#{d['bk']}' của '#{defn.name}' (đã bị Purge?) - chỉ xóa layer.")
      elsif st0 && !same_stats?(st0, def_stats(bk))
        log("Bản sao lưu '#{d['bk']}' không còn nguyên vẹn (#{stats_str(def_stats(bk))} so với gốc #{stats_str(st0)}) " \
            '- KHÔNG khôi phục để tránh hỏng tấm, chỉ xóa layer.')
      else
        faces = ents.grep(Sketchup::Face).select(&:valid?)
        ents.erase_entities(faces) unless faces.empty?
        edges = ents.grep(Sketchup::Edge).select(&:valid?)
        ents.erase_entities(edges) unless edges.empty?
        ents.add_instance(bk, Geom::Transformation.new).explode
        now = def_stats(defn)
        if st0
          log("Khôi phục '#{defn.name}': #{same_stats?(st0, now) ? 'ĐÚNG như gốc' : 'KHÁC GỐC'} " \
              "- hiện [#{stats_str(now)}], gốc [#{stats_str(st0)}]")
        end
        drop_backup(model, bk)
        n += 1
      end
    end
    n += restore_legacy(model, defn, d) if d && d['feats']
    defn.delete_attribute(DICT) if d
    n
  end

  # Dành cho tấm đã tạo bằng bản cũ (mộng/ngàm cắt thẳng vào hình học)
  def self.restore_legacy(model, defn, d)
    feats = JSON.parse(d['feats'])
    orig  = JSON.parse(d['orig'])
    ents = defn.entities
    lv = Geom::Vector3d.new(*orig['l'])
    hv = Geom::Vector3d.new(*orig['h'])
    tv = Geom::Vector3d.new(*orig['t'])
    tol = 0.001
    feats.each do |f|
      if f['type'] == 'tenon'
        lend = f['lend']
        es = f['es']
        pred = ->(v) { pr = dot(v.position, lv); es > 0 ? pr >= lend - tol : pr <= lend + tol }
        beyond = ->(v) { pr = dot(v.position, lv); es > 0 ? pr > lend + tol : pr < lend - tol }
      else
        l1, l2, h1, h2 = f['l1'], f['l2'], f['h1'], f['h2']
        tc = f['tcut']
        cs = f['cut_sign']
        pred = lambda do |v|
          q = v.position
          a = dot(q, lv)
          b = dot(q, hv)
          a >= l1 - tol && a <= l2 + tol && b >= h1 - tol && b <= h2 + tol
        end
        beyond = ->(v) { (tc - dot(v.position, tv)) * cs > tol }
      end
      faces = ents.grep(Sketchup::Face).select { |fc| fc.vertices.all?(&pred) && fc.vertices.any?(&beyond) }
      ents.erase_entities(faces) unless faces.empty?
      edges = ents.grep(Sketchup::Edge).select { |e| e.vertices.all?(&pred) && e.vertices.any?(&beyond) }
      ents.erase_entities(edges) unless edges.empty?
      face = ents.add_face(f['pts'].map { |q| Geom::Point3d.new(*q) })
      next unless face
      face.reverse! if f['n'] && dot(face.normal, Geom::Vector3d.new(*f['n'])) < 0
      face.material = model.materials[f['mat']] if f['mat'] && model.materials[f['mat']]
      face.back_material = model.materials[f['bmat']] if f['bmat'] && model.materials[f['bmat']]
    end

    # kiểm tra còn sót hình học ngoài khối gốc (do SketchUp tự gộp mặt cùng phẳng) -> dựng lại khối hộp
    verts = safe_vertices(ents.grep(Sketchup::Edge)).map(&:position)
    e = 0.002
    bad = verts.any? do |q|
      a = dot(q, lv)
      b = dot(q, hv)
      c = dot(q, tv)
      a > orig['lmax'] + e || a < orig['lmin'] - e || b > orig['hmax'] + e || b < orig['hmin'] - e ||
        c > orig['tmax'] + e || c < orig['tmin'] - e
    end
    if bad
      log("Tấm '#{defn.name}': khôi phục thường chưa sạch -> dựng lại thành khối hộp theo kích thước gốc")
      rebuild_box(model, defn, orig, lv, hv, tv)
    end
    feats.size
  end

  def self.rebuild_box(_model, defn, orig, lv, hv, tv)
    ents = defn.entities
    big = ents.grep(Sketchup::Face).max_by(&:area)
    mat = big ? big.material : nil
    bmat = big ? big.back_material : nil
    ents.erase_entities(ents.grep(Sketchup::Face))
    ed = ents.grep(Sketchup::Edge)
    ents.erase_entities(ed) unless ed.empty?
    pt = lambda do |l, h, t|
      Geom::Point3d.new(lv.x * l + hv.x * h + tv.x * t, lv.y * l + hv.y * h + tv.y * t, lv.z * l + hv.z * h + tv.z * t)
    end
    f = ents.add_face(pt.call(orig['lmin'], orig['hmin'], orig['tmin']), pt.call(orig['lmax'], orig['hmin'], orig['tmin']),
                      pt.call(orig['lmax'], orig['hmax'], orig['tmin']), pt.call(orig['lmin'], orig['hmax'], orig['tmin']))
    th = orig['tmax'] - orig['tmin']
    f.pushpull(dot(f.normal, tv) > 0 ? th : -th)
    ents.grep(Sketchup::Face).each do |x|
      x.material = mat if mat
      x.back_material = bmat if bmat
    end
  end

  def self.restore_items(model, items)
    leaves = collect_leaves(model, items, true, [])
    defs = leaves.map { |x| x[:inst].definition }.uniq { |d| d.entityID }
    raise 'Đã hủy khôi phục.' unless confirm_modified(defs)
    defs.sum { |d| restore_definition(model, d) }
  end

  # --------------------------------------------------------------- TẠO LIÊN KẾT
  def self.sigset(h)
    h.keys.sort.join('##')
  end

  def self.add_feat(feats, pan_of, pn, spec)
    id = pn.inst.entityID
    pan_of[id] ||= pn
    sig = spec.map { |k, v| "#{k}=#{v.is_a?(Float) ? v.round(4) : v}" }.join('|')
    feats[id][sig] = spec
  end

  def self.generate(model, items, prm)
    leaves = collect_leaves(model, items, false, skip_words(prm['skip_names']))
    raise 'Không tìm thấy tấm nào trong vùng chọn (nhớ chọn các group/component của cụm tủ).' if leaves.empty?
    if prm['scope'] == 'drawer'
      n_all = leaves.size
      leaves = leaves.select { |x| drawer_part?(x) }
      log("Phạm vi ngăn kéo: giữ #{leaves.size}/#{n_all} tấm (#{leaves.map { |x| pname(x[:inst]) }.first(12).join(', ')})")
      if leaves.empty?
        raise 'Không tìm thấy tấm hộp ngăn kéo nào trong vùng chọn. Plugin nhận tấm có mã ABF/Fuji FRONT/BACK/ENDL/ENDR_DRAWER ' \
              'hoặc nằm trong group có tên chứa "ngăn kéo"/"hộc kéo"/"drawer".'
      end
    end

    # 1. đưa về biên dạng gốc (nếu đã từng tạo) để chạy lại không bị chồng mộng
    ldefs = leaves.map { |x| x[:inst].definition }.uniq { |d| d.entityID }
    raise 'Đã hủy.' unless confirm_modified(ldefs)
    ldefs.each { |d| restore_definition(model, d) }

    panels = leaves.map { |x| Panel.build(x[:inst], x[:tr], x[:key]) }.compact
    raise 'Không có tấm hợp lệ (cần group/component dạng khối hộp có mặt).' if panels.empty?

    cents = {}
    panels.group_by(&:key).each do |k, ps|
      pts = ps.map(&:center_w)
      n = pts.size.to_f
      cents[k] = Geom::Point3d.new(pts.sum(&:x) / n, pts.sum(&:y) / n, pts.sum(&:z) / n)
    end

    skip_h = prm['skip_horizontal']
    tol = prm['tol'].mm
    cands = []
    panels.each_with_index do |a, ia|
      next if skip_h && a.horizontal?
      [1, -1].each do |es|
        panels.each_with_index do |b, ib|
          next if ia == ib
          next if skip_h && b.horizontal?
          # lọc nhanh: phải vuông góc (L của A // T của B) và hộp bao chạm nhau
          next if dot(a.wl, b.wt).abs < 0.999
          next unless a.near?(b, tol)
          c = contact(a, es, b, tol)
          cands << c.merge(ia: ia, ib: ib, es: es) if c
        end
      end
    end
    cands.sort_by! { |c| -c[:ratio] }
    taken_end = {}
    taken_pair = {}
    joints = []
    cands.each do |c|
      next if taken_end[[c[:ia], c[:es]]]
      next if taken_pair[[c[:ib], c[:ia]]]
      taken_end[[c[:ia], c[:es]]] = true
      taken_pair[[c[:ia], c[:ib]]] = true
      joints << c
    end
    if joints.empty?
      raise "Không phát hiện chỗ tiếp xúc nào giữa đầu tấm và mặt tấm khác (#{panels.size} tấm). " \
            'Thử tăng "Sai số tiếp xúc" hoặc bỏ tick "Bỏ qua tấm nằm ngang".'
    end

    feats = Hash.new { |h, k| h[k] = {} }
    pan_of = {}
    panels.each { |pn| pan_of[pn.inst.entityID] ||= pn; feats[pn.inst.entityID] }
    nt = 0
    nm = 0
    joints.each do |j|
      a = panels[j[:ia]]
      b = panels[j[:ib]]
      ts = tenon_spec(a, j[:es], prm, cents[a.key])
      ms = prm['make_slot'] ? mortise_spec(b, a, ts, j[:bt], prm, cents[b.key]) : nil
      next if prm['make_slot'] && ms.nil?
      if prm['make_tenon']
        add_feat(feats, pan_of, a, ts)
        nt += 1
      end
      if ms
        add_feat(feats, pan_of, b, ms)
        nm += 1
      end
      log("Liên kết: '#{pname(a.inst)}' -> '#{pname(b.inst)}' (độ phủ #{(j[:ratio] * 100).round}%)")
    end

    # 2. áp dụng theo definition (giữ nguyên group nếu dùng chung, make_unique khi cần)
    tasks = []
    pan_of.values.group_by { |pn| pn.inst.definition.entityID }.each do |_id, pns|
      defn = pns.first.inst.definition
      ids = pns.map { |pn| pn.inst.entityID }
      insts = begin
        defn.instances
      rescue StandardError
        []
      end
      outside = insts.any? { |i| !ids.include?(i.entityID) }
      groups = pns.group_by { |pn| sigset(feats[pn.inst.entityID]) }
      keep = outside ? nil : groups.max_by { |_s, ps| ps.size }[0]
      groups.each do |s, ps|
        next if s == keep
        ps.each do |pn|
          if pn.inst.respond_to?(:make_unique) && (pn.inst.definition.instances.size > 1)
            pn.inst.make_unique
          end
          tasks << [pn, pn.inst.definition]
        end
      end
      if keep
        pn0 = groups[keep].first
        tasks << [pn0, pn0.inst.definition]
      end
    end
    failed = []
    tasks.each do |pn, d|
      begin
        apply_features(model, pn, d, feats[pn.inst.entityID].values, prm)
      rescue StandardError => e
        log_error(e, "tấm '#{pname(pn.inst)}'", false)
        failed << "#{pname(pn.inst)}: #{e.message}"
        begin
          restore_definition(model, d)
        rescue StandardError => e2
          log_error(e2, 'rollback', false)
        end
      end
    end
    show_console unless failed.empty?
    model.set_attribute(DICT, 'params', JSON.generate(prm))
    [nt, nm, panels.size, failed]
  end

  # --------------------------------------------------------------------- dialog
  # Mỗi field: [key, nhãn đầy đủ (tooltip), kiểu, giá trị, lựa chọn, ui]
  # ui: row = nhãn hàng (các field liên tiếp cùng row gộp chung 1 hàng), cap = nhãn ngắn trong ô,
  #     step = bước số, dog = chỉ hiện khi kiểu mộng là dogbone
  def self.sections
    s = method(:setting)
    g = ->(k, d) { s.call("p_#{k}", d) }
    [
      ['Mộng dương', [
        [:scope, 'Phạm vi đánh mộng khi chọn cả tủ', :select, g.call('scope', 'all'),
         [['all', 'Tất cả tấm trong vùng chọn'], ['drawer', 'Chỉ hộp ngăn kéo (trước, sau, thành)']], { row: 'Phạm vi' }],
        [:make_tenon, 'Tạo mộng dương (thêm phần nhô ra ở đầu tấm)', :check, g.call('make_tenon', true), nil, {}],
        [:len, 'Chiều sâu mộng - chiều dài tạo thêm (mm)', :num, g.call('len', 8.0), nil, { row: 'Sâu mộng (mm)' }],
        [:m_up, 'Cách mép trên của tấm (mm)', :num, g.call('m_up', 5.0), nil, { row: 'Cách mép (mm)', cap: 'Trên' }],
        [:m_down, 'Cách mép dưới của tấm (mm)', :num, g.call('m_down', 5.0), nil, { row: 'Cách mép (mm)', cap: 'Dưới' }],
        [:style, 'Kiểu biên dạng mộng', :select, g.call('style', 'dogbone'),
         [['dogbone', 'Dogbone - khoét bán nguyệt chân mộng'], ['straight', 'Mộng thẳng (chữ nhật)']], { row: 'Kiểu mộng' }],
        [:cutter_d, 'Dogbone: đường kính dao khoét (mm)', :num, g.call('cutter_d', 6.0), nil,
         { row: 'Dogbone', cap: 'Ø dao', dog: true }],
        [:relief, 'Dogbone: chân mộng tới mép xa vết khoét (mm, >= đường kính dao, <= chiều sâu mộng)', :num,
         g.call('relief', 6.0), nil, { row: 'Dogbone', cap: 'Khử dao', dog: true }],
        [:segs, 'Dogbone: số đoạn chia cung tròn (2-48, nên 12)', :num, g.call('segs', 12), nil,
         { row: 'Dogbone', cap: 'Số đoạn', step: 1, dog: true }],
        [:side, 'Layer/mộng sát mặt', :select, g.call('side', 'out'),
         [['out', 'Mặt ngoài của hộc/tủ'], ['in', 'Mặt trong'], ['center', 'Ở giữa bề dày']], { row: 'Sát mặt' }],
        [:l_ext_up, 'Layer mộng: nới rộng trên (mm)', :num, g.call('l_ext_up', 0.0), nil, { row: 'Nới layer (mm)', cap: 'Trên' }],
        [:l_ext_down, 'Layer mộng: nới rộng dưới (mm)', :num, g.call('l_ext_down', 0.0), nil, { row: 'Nới layer (mm)', cap: 'Dưới' }],
        [:l_ext_left, 'Layer mộng: nới rộng trái (mm, theo góc nhìn)', :num, g.call('l_ext_left', 0.0), nil, { row: 'Nới layer (mm)', cap: 'Trái' }],
        [:l_ext_right, 'Layer mộng: nới rộng phải (mm, theo góc nhìn)', :num, g.call('l_ext_right', 0.0), nil, { row: 'Nới layer (mm)', cap: 'Phải' }],
        [:tag_out, 'Tên layer (tag) mộng - mặt ngoài', :text, g.call('tag_out', 'ABF_Dogbone_Up_8.5'), nil, { row: 'Tag mộng', cap: 'Mặt ngoài' }],
        [:tag_in, 'Tên layer (tag) mộng - mặt trong/giữa', :text, g.call('tag_in', 'ABF_DOGBONE_R3_A12'), nil, { row: 'Tag mộng', cap: 'Trong/giữa' }]
      ]],
      ['Mộng âm', [
        [:make_slot, 'Tạo layer mộng âm (face trên tấm bên, không khoét)', :check, g.call('make_slot', true), nil, {}],
        [:slot_w, 'Độ rộng mộng âm (mm) - 0 = bằng bề dày mộng', :num, g.call('slot_w', 0.0), nil, { row: 'Rộng (0=tự động)' }],
        [:d_front, 'Cách trước: mép đầu TRƯỚC tới mộng âm (mm, 0 = giữ vị trí mộng)', :num, g.call('d_front', 0.0), nil,
         { row: 'Cách mép (0=giữ)', cap: 'Trước' }],
        [:d_back, 'Cách sau: mép đầu SAU tới mộng âm (mm, 0 = giữ vị trí mộng)', :num, g.call('d_back', 0.0), nil,
         { row: 'Cách mép (0=giữ)', cap: 'Sau' }],
        [:e_up, 'Nới rộng trên (mm)', :num, g.call('e_up', 0.0), nil, { row: 'Nới rộng (mm)', cap: 'Trên' }],
        [:e_down, 'Nới rộng dưới (mm)', :num, g.call('e_down', 0.0), nil, { row: 'Nới rộng (mm)', cap: 'Dưới' }],
        [:e_left, 'Nới rộng trái (mm, theo góc nhìn)', :num, g.call('e_left', 0.0), nil, { row: 'Nới rộng (mm)', cap: 'Trái' }],
        [:e_right, 'Nới rộng phải (mm, theo góc nhìn)', :num, g.call('e_right', 0.0), nil, { row: 'Nới rộng (mm)', cap: 'Phải' }],
        [:slot_tag_out, 'Tên layer (tag) mộng âm - mặt ngoài', :text, g.call('slot_tag_out', 'ABF_Dogbone_Up_8.5'), nil,
         { row: 'Tag mộng âm', cap: 'Mặt ngoài' }],
        [:slot_tag_in, 'Tên layer (tag) mộng âm - mặt trong', :text, g.call('slot_tag_in', 'ABF_DOGBONE_R3_A12'), nil,
         { row: 'Tag mộng âm', cap: 'Mặt trong' }]
      ]],
      ['Chung', [
        [:skip_names, 'Bỏ qua tấm có tên chứa (cách nhau dấu phẩy)', :text, g.call('skip_names', 'cánh'), nil, { row: 'Bỏ qua tên chứa' }],
        [:skip_horizontal, 'Bỏ qua tấm nằm ngang (đáy, nóc...)', :check, g.call('skip_horizontal', true), nil, {}],
        [:tol, 'Sai số tiếp xúc (mm)', :num, g.call('tol', 1.0), nil, { row: 'Sai số tiếp xúc' }]
      ]]
    ]
  end

  def self.typed(secs, raw)
    out = {}
    secs.each do |_t, fs|
      fs.each do |k, _l, type, _d, _o|
        v = raw[k.to_s]
        out[k.to_s] = case type
                      when :num then v.to_s.tr(',', '.').to_f
                      when :check then v == true || v == 'true'
                      else v.to_s
                      end
      end
    end
    out
  end

  def self.fmt_num(v)
    f = v.to_f
    f == f.round ? f.round.to_s : f.round(3).to_s
  end

  def self.field_html(f)
    key, label, type, value, opts, ui = f
    id = key.to_s
    tip = CGI.escapeHTML(label)
    case type
    when :num
      "<input type='number' id='#{id}' step='#{ui[:step] || 0.5}' value='#{fmt_num(value)}' title='#{tip}'>"
    when :text
      "<input type='text' id='#{id}' value='#{CGI.escapeHTML(value.to_s)}' title='#{tip}'>"
    else
      o = opts.map { |v, l| "<option value='#{v}' #{v == value ? 'selected' : ''}>#{CGI.escapeHTML(l)}</option>" }.join
      "<select id='#{id}' title='#{tip}'>#{o}</select>"
    end
  end

  # Gom các field liên tiếp cùng ui[:row] thành 1 hàng: nhãn bên trái, các ô nhỏ bên phải
  def self.tab_html(fields)
    fields.slice_when { |a, b| a[5][:row].nil? || a[5][:row] != b[5][:row] }.map do |grp|
      f0 = grp.first
      ui = f0[5]
      dog = ui[:dog] ? ' dog' : ''
      if f0[2] == :check
        next "<label class='chk' title='#{CGI.escapeHTML(f0[1])}'><input type='checkbox' id='#{f0[0]}' " \
             "#{f0[3] ? 'checked' : ''}> #{CGI.escapeHTML(f0[1])}</label>"
      end
      cells = grp.map do |f|
        cap = f[5][:cap] ? "<span>#{CGI.escapeHTML(f[5][:cap])}</span>" : ''
        "<label class='c'>#{cap}#{field_html(f)}</label>"
      end.join
      "<div class='r#{dog}'><div class='l' title='#{CGI.escapeHTML(f0[1])}'>#{CGI.escapeHTML(ui[:row] || f0[1])}</div>" \
        "<div class='m' style='grid-template-columns:repeat(#{grp.size},minmax(0,1fr))'>#{cells}</div></div>"
    end.join("\n")
  end

  def self.build_html(secs, info)
    tabs = secs.each_with_index.map { |(t, _), i| "<button class='tb' data-i='#{i}'>#{CGI.escapeHTML(t)}</button>" }.join
    panes = secs.each_with_index.map { |(_, fs), i| "<div class='pane' data-i='#{i}'>#{tab_html(fs)}</div>" }.join("\n")
    ids = secs.flat_map { |_t, fs| fs.map { |f| [f[0].to_s, f[2].to_s] } }
    <<-HTML
<!DOCTYPE html><html><head><meta charset="utf-8">
<style>
*{box-sizing:border-box}
html,body{margin:0;height:100%;overflow:hidden}
body{font:12px 'Segoe UI',Arial,sans-serif;color:#222;background:#f6f7f9;display:flex;flex-direction:column}
.top{padding:8px 12px 0;background:#fff;border-bottom:1px solid #d5dbe1}
.info{font-size:11.5px;color:#456;margin-bottom:6px}
.tabs{display:flex;gap:2px}
.tb{flex:1;padding:6px 4px;border:1px solid #d5dbe1;border-bottom:0;background:#eef1f4;border-radius:4px 4px 0 0;cursor:pointer;font:600 12px 'Segoe UI',Arial}
.tb.on{background:#f6f7f9;color:#2a7de1;position:relative;top:1px}
.body{flex:1;overflow:auto;padding:8px 12px}
.pane{display:none}.pane.on{display:block}
.r{display:grid;grid-template-columns:118px 1fr;gap:8px;align-items:end;margin:0 0 7px}
.l{padding-bottom:5px;color:#333;cursor:help}
.m{display:grid;gap:4px}
.c span{display:block;font-size:10.5px;color:#678;margin-bottom:1px}
input[type=number],input[type=text],select{width:100%;padding:3px 4px;height:24px;border:1px solid #b9c2cb;border-radius:3px;font:12px 'Segoe UI',Arial;background:#fff}
input:focus,select:focus{outline:2px solid #9cc3f5;border-color:#2a7de1}
.chk{display:block;margin:2px 0 8px;font-weight:600}
.warn{color:#c0392b;font-size:11px;margin:-3px 0 7px 126px;display:none}
.foot{display:flex;align-items:center;gap:8px;padding:8px 12px;background:#fff;border-top:1px solid #d5dbe1}
.foot .k{flex:1;color:#889;font-size:11px}
button.b{padding:6px 16px;border:1px solid #b9c2cb;border-radius:3px;background:#fff;cursor:pointer;font:12px 'Segoe UI',Arial}
button.ok{background:#2a7de1;border-color:#2a7de1;color:#fff;font-weight:600}
</style></head><body>
<div class="top"><div class="info">#{info}</div><div class="tabs">#{tabs}</div></div>
<div class="body">#{panes}<div class="warn" id="w"></div></div>
<div class="foot"><span class="k" title="Rê chuột lên nhãn để xem giải thích đầy đủ">Enter: tạo · Esc: hủy</span>
<button class="b" onclick="sketchup.cancel()">Hủy</button><button class="b ok" onclick="go()">Tạo liên kết</button></div>
<script>
var IDS=#{JSON.generate(ids)};
function $(i){return document.getElementById(i);}
function tab(i){[].forEach.call(document.querySelectorAll('.tb,.pane'),function(e){e.classList.toggle('on',e.getAttribute('data-i')==i);});
  try{localStorage.setItem('hpdb_tab',i);}catch(e){}}
[].forEach.call(document.querySelectorAll('.tb'),function(b){b.onclick=function(){tab(b.getAttribute('data-i'));};});
var t0=0;try{t0=localStorage.getItem('hpdb_tab')||0;}catch(e){}tab(t0);
function upd(){var dog=$('style').value=='dogbone';
  [].forEach.call(document.querySelectorAll('.dog'),function(e){e.style.display=dog?'':'none';});
  var w=$('w'),d=+$('cutter_d').value,k=+$('relief').value,l=+$('len').value,m='';
  if(dog){if(k<d)m='Khử dao phải ≥ Ø dao ('+d+' mm).';else if(k>l)m='Khử dao phải ≤ sâu mộng ('+l+' mm).';}
  w.textContent=m;w.style.display=m?'block':'none';
  var r=document.querySelectorAll('.dog');if(r.length)r[r.length-1].insertAdjacentElement('afterend',w);return m;}
['style','cutter_d','relief','len'].forEach(function(i){$(i).addEventListener('input',upd);$(i).addEventListener('change',upd);});upd();
function go(){if(upd()){tab(0);$('relief').focus();return;}var o={};IDS.forEach(function(p){var e=$(p[0]);o[p[0]]=(p[1]=='check')?e.checked:e.value;});sketchup.apply(JSON.stringify(o));}
document.addEventListener('keydown',function(e){if(e.key=='Enter'&&e.target.tagName!='SELECT'){e.preventDefault();go();}
  else if(e.key=='Escape'){sketchup.cancel();}});
</script></body></html>
    HTML
  end

  # HP LINK (if installed) works the edited boards out again: its edge banding comes back on
  # the faces rebuilt here, and the drawer sides with mortises lose only their bottom band.
  # Full quiet update, not after_external_edit(items): after OneClick redraws a cabinet its
  # HP LINK relations still hold the old ids, so a filter on the selected (new) ids misses
  # them and the drawer sides keep their bottom band. The full update finds redrawn cabinets
  # by sheet_id and skips cabinets that did not change.
  def self.notify_hp_link(model, items)
    return unless defined?(::HPLink3)
    if ::HPLink3.respond_to?(:update)
      ::HPLink3.update(model, true)
    elsif ::HPLink3.respond_to?(:after_external_edit)
      ::HPLink3.after_external_edit(model, items)
    end
  rescue StandardError => e
    log("Không báo được HP LINK cập nhật: #{e.message}", true)
  end

  def self.operation(name, items = nil)
    model = Sketchup.active_model
    model.start_operation(name, true)
    begin
      res = yield(model)
      model.commit_operation
      notify_hp_link(model, items) if res && items
      res
    rescue StandardError => e
      model.abort_operation
      log_error(e, name)
      UI.messagebox("Lỗi: #{e.message}\n\n(Chi tiết trong Ruby Console - nút Console trên toolbar)")
      nil
    end
  end

  def self.selected_items(model)
    model.selection.to_a.select { |e| inst?(e) }
  end

  # ------------------------------------------------------------------ lệnh
  def self.run_generate
    model = Sketchup.active_model
    items = selected_items(model)
    if items.empty?
      UI.messagebox('Hãy chọn các group/component cần tạo liên kết (có thể chọn cả cụm tủ/hộc kéo, lồng nhiều lớp group).')
      return
    end
    secs = sections
    info = "Đã chọn <b>#{items.size}</b> đối tượng - plugin tự tìm các tấm bên trong và chỗ đầu tấm áp vào mặt tấm khác."
    @dlg.close if @dlg && @dlg.visible?
    @dlg = UI::HtmlDialog.new(
      dialog_title: "HP Dogbone - Tạo liên kết - v#{BUILD}", scrollable: false, resizable: true,
      width: 470, height: 560, min_width: 400, min_height: 380,
      style: UI::HtmlDialog::STYLE_DIALOG
    )
    @dlg.set_html(build_html(secs, info))
    @dlg.add_action_callback('cancel') { |_c| @dlg.close }
    @dlg.add_action_callback('apply') do |_c, json|
      @dlg.close
      # Chạy sau khi callback trả về để cửa sổ HtmlDialog đóng hẳn, không bị treo trắng trong lúc tính.
      # Cờ `done` chống lỗi SketchUp: timer có messagebox bên trong có thể bắn lặp.
      done = false
      UI.start_timer(0.05, false) do
        next if done
        done = true
        run_generate_with(items, secs, json)
      end
    end
    @dlg.show
    @dlg.center if @dlg.respond_to?(:center)
  end

  def self.run_generate_with(items, secs, json)
    items = items.select(&:valid?)
    prm = typed(secs, JSON.parse(json))
    prm.each { |k, v| save_setting("p_#{k}", v) unless setting("p_#{k}", nil) == v }
    r = operation('Tạo liên kết mộng ngàm', items) { |m| generate(m, items, prm) }
    return unless r
    msg = "Đã tạo #{r[0]} mộng, #{r[1]} ngàm trên #{r[2]} tấm."
    Sketchup.status_text = msg
    log(msg)
    return if r[3].empty?
    UI.messagebox("Có #{r[3].size} tấm bị lỗi và đã được trả về nguyên trạng:\n\n" + r[3].first(5).join("\n") +
                  "\n\n(Chi tiết trong Ruby Console)")
  rescue StandardError => e
    log_error(e, 'dialog')
  end

  def self.run_update
    model = Sketchup.active_model
    items = selected_items(model)
    if items.empty?
      UI.messagebox('Hãy chọn cụm (group/component) cần cập nhật lại liên kết.')
      return
    end
    prm = nil
    src = nil
    leaves = collect_leaves(model, items, true, [])
    leaves.each do |x|
      d = x[:inst].definition.attribute_dictionary(DICT)
      next unless d && d['params']
      prm = JSON.parse(d['params'])
      src = pname(x[:inst])
      break
    end
    # Tấm do OneClick vẽ lại (đổi kích thước / liên kết) không còn thông số -> dùng thông số lần tạo gần nhất của model
    if prm.nil? && (saved = model.get_attribute(DICT, 'params'))
      prm = JSON.parse(saved)
      src = 'lần tạo gần nhất trong model'
    end
    log("Cập nhật: tìm thấy #{leaves.size} tấm trong vùng chọn; thông số lấy từ #{src ? "'#{src}'" : 'không có'}")
    unless prm
      UI.messagebox('Model chưa có thông số liên kết đã lưu (file tạo bằng bản cũ). Mở hộp thoại "Tạo liên kết" để chọn thông số.')
      run_generate
      return
    end
    r = operation('Cập nhật liên kết mộng ngàm', items) { |m| generate(m, items, prm) }
    return unless r
    msg = "Đã cập nhật: #{r[0]} mộng, #{r[1]} ngàm trên #{r[2]} tấm theo kích thước hiện tại."
    Sketchup.status_text = msg
    log(msg)
    if r[3].empty?
      UI.messagebox(msg)
    else
      UI.messagebox("#{msg}\n\nCó #{r[3].size} tấm lỗi (đã trả về nguyên trạng):\n" + r[3].first(5).join("\n"))
    end
  end

  def self.run_restore
    model = Sketchup.active_model
    items = selected_items(model)
    if items.empty?
      return unless UI.messagebox('Không chọn gì: khôi phục biên dạng của TẤT CẢ tấm trong model?', MB_YESNO) == IDYES
      items = model.entities.select { |e| inst?(e) }
    end
    n = operation('Khôi phục biên dạng tấm', items) { |m| restore_items(m, items) }
    return if n.nil?
    msg = "Đã khôi phục #{n} chi tiết mộng/ngàm."
    Sketchup.status_text = msg
    log(msg)
  end

  def self.about
    UI.messagebox("HP Dogbone - build #{BUILD}\n(file loader: #{loader_version.inspect}, main.rb: #{File.expand_path(__FILE__)})\n\n" \
                  "• Tạo liên kết: chọn cả cụm -> tự sinh mộng dương, ngàm âm và layer.\n" \
                  "• Cập nhật: sau khi đổi kích thước tấm, tạo lại theo thông số đã lưu.\n" \
                  "• Khôi phục: bỏ toàn bộ mộng/ngàm/layer, trả tấm về biên dạng gốc.\n" \
                  "• Console: mở Ruby Console và in nhật ký lỗi.")
  end

  def self.safe(name)
    yield
  rescue StandardError => e
    log_error(e, name)
    UI.messagebox("Lỗi: #{e.message}\n\n(Chi tiết trong Ruby Console)")
  end


  # ------------------------------------------- kiểm tra file loader (.rb) - chỉ báo, không tự ghi file
  def self.loader_path
    File.expand_path(File.join(File.dirname(__FILE__), '..', 'hp_dogbone.rb'))
  end

  def self.loader_version
    txt = File.read(loader_path, encoding: 'UTF-8')
    txt[/VERSION\s*=\s*'([^']+)'/, 1]
  rescue StandardError
    nil
  end

  def self.check_loader
    lv = loader_version
    return if lv == BUILD
    log("CẢNH BÁO: main.rb là build #{BUILD} nhưng file loader #{loader_path} ghi #{lv.inspect}. " \
        'Hãy cài lại plugin bằng file .rbz mới.')
  rescue StandardError => e
    log("Không kiểm tra được file loader: #{e.message}")
  end

  # ---------------------------------------------------------- toolbar / menu
  check_loader

  unless file_loaded?(__FILE__)
    mkcmd = lambda do |label, icon, tip, &blk|
      c = UI::Command.new(label) { HpDogbone.safe(label, &blk) }
      c.small_icon = File.join(ICON_DIR, icon)
      c.large_icon = File.join(ICON_DIR, icon)
      c.tooltip = tip
      c.status_bar_text = tip
      c
    end
    c1 = mkcmd.call('Tạo liên kết mộng ngàm', 'lien_ket.svg', 'Tạo liên kết mộng ngàm + layer cho vùng chọn') { HpDogbone.run_generate }
    c2 = mkcmd.call('Cập nhật liên kết', 'cap_nhat.svg', 'Cập nhật lại mộng/ngàm/layer sau khi đổi kích thước') { HpDogbone.run_update }
    c3 = mkcmd.call('Khôi phục biên dạng tấm', 'khoi_phuc.svg', 'Khôi phục biên dạng gốc của tấm (bỏ mộng/ngàm/layer)') { HpDogbone.run_restore }
    c4 = mkcmd.call('Ruby Console / báo lỗi', 'console.svg', 'Mở Ruby Console và xem nhật ký lỗi của plugin') { HpDogbone.console_report }
    c5 = UI::Command.new("Giới thiệu v#{BUILD}") { HpDogbone.about }

    tb = UI::Toolbar.new('HP Dogbone')
    [c1, c2, c3].each { |c| tb.add_item(c) }
    if Sketchup.read_default(PREF, 'tb_init_hp', nil).nil?
      tb.show
      Sketchup.write_default(PREF, 'tb_init_hp', true)
    else
      tb.restore
    end
    menu = UI.menu('Extensions').add_submenu('HP Dogbone')
    [c1, c2, c3, c4].each { |c| menu.add_item(c) }
    menu.add_separator
    menu.add_item(c5)
    file_loaded(__FILE__)
  end
end
