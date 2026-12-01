# encoding: UTF-8
# API SketchUp giả lập tối thiểu để chạy plugin ngoài SketchUp (ruby -I tests tests/run_tests.rb)
class Numeric
  def mm; to_f / 25.4; end
  def to_mm; to_f * 25.4; end
end

# SketchUp: String#to_l đọc độ dài theo đơn vị ghi trong chữ ("608mm", "60.8cm", "23.9\"", "1' 11 15/16\"")
class String
  def to_l
    t = strip
    return Regexp.last_match(1).to_f.mm if t =~ /\A(-?[\d.]+)\s*mm\z/
    return Regexp.last_match(1).to_f.mm * 10 if t =~ /\A(-?[\d.]+)\s*cm\z/
    return Regexp.last_match(1).to_f.mm * 1000 if t =~ /\A(-?[\d.]+)\s*m\z/
    if t =~ %r{\A(?:(\d+)'\s*)?(?:(\d+(?:\.\d+)?)\s*)?(?:(\d+)/(\d+))?\s*"?\z} && !t.empty?
      return Regexp.last_match(1).to_i * 12.0 + Regexp.last_match(2).to_f + (Regexp.last_match(4) ? Regexp.last_match(3).to_f / Regexp.last_match(4).to_f : 0)
    end
    raise ArgumentError, "Cannot convert \"#{self}\" to Length"
  end
end

module Geom
  class Vector3d
    attr_reader :x, :y, :z
    def initialize(x = 0, y = 0, z = 0); @x, @y, @z = x.to_f, y.to_f, z.to_f; end
    def length; Math.sqrt(x * x + y * y + z * z); end
    def normalize; l = length; Vector3d.new(x / l, y / l, z / l); end
    def cross(o); Vector3d.new(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x); end
    def to_a; [x, y, z]; end
  end

  class Point3d < Vector3d
    def -(o); Vector3d.new(x - o.x, y - o.y, z - o.z); end
    def distance(o); (self - o).length; end
  end

  class Transformation
    def *(o); o; end
    def inverse; self; end
    def to_a; [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]; end
  end
end

# Thuộc tính kiểu SketchUp (attribute_dictionary / get / set / delete)
module FakeAttrs
  def attrs; @attrs ||= {}; end
  def attribute_dictionary(d); attrs[d]; end
  def get_attribute(d, k, default = nil); (attrs[d] || {}).fetch(k, default); end
  def set_attribute(d, k, v); (attrs[d] ||= {})[k] = v; end
  def delete_attribute(d, k = nil); k ? (attrs[d] || {}).delete(k) : attrs.delete(d); end
end

module Sketchup
  class Vertex
    attr_reader :position
    def initialize(p); @position = p; end
    def valid?; true; end
  end

  class Face
    include FakeAttrs
    attr_reader :area
    def initialize(a); @area = a; @valid = true; end
    def valid?; @valid; end
    def erase!; @valid = false; end
  end

  class Edge
    attr_reader :faces, :start, :end
    def initialize(faces, a = nil, b = nil); @faces = faces; @start = a; @end = b; @valid = true; end
    def valid?; @valid; end
    def erase!; @valid = false; end
  end

  class Entities
    attr_reader :items
    def initialize(owner = nil); @items = []; @owner = owner; end
    def grep(k); @items.select { |e| k === e && (!e.respond_to?(:valid?) || e.valid?) }; end
    def to_a; @items.dup; end
    def each(&b); @items.each(&b); end
    def <<(e); @items << e; e; end
    def erase_entities(list); list.each(&:erase!); @items -= list; end
    def add_instance(defn, _tr)
      inst = ComponentInstance.new(defn)
      inst.parent_entities = self
      @items << inst
      defn.instances << inst
      inst
    end
  end

  class ComponentDefinition
    include FakeAttrs
    attr_accessor :name
    attr_reader :entities, :instances
    def initialize(name); @name = name; @entities = Entities.new(self); @instances = []; end
    def entityID; object_id; end
  end

  class ComponentInstance
    include FakeAttrs
    attr_accessor :name, :parent_entities
    attr_reader :definition
    def initialize(defn, name = ''); @definition = defn; @name = name; @valid = true; end
    def valid?; @valid; end
    def erase!; @valid = false; parent_entities&.items&.delete(self); end
    def hidden?; false; end
    def layer; nil; end
    def transformation; Geom::Transformation.new; end
    def entityID; object_id; end
    # explode: chép hình học của definition vào entities cha
    def explode
      definition.entities.items.each { |e| parent_entities << e.dup if e.is_a?(Face) || e.is_a?(Edge) }
      erase!
    end
  end

  class Group < ComponentInstance; end

  class Definitions
    def initialize; @list = []; end
    def add(name); d = ComponentDefinition.new(name); @list << d; d; end
    def [](name); @list.find { |d| d.name == name }; end
    def remove(d); @list.delete(d); end
    def to_a; @list.dup; end
  end

  class Model
    include FakeAttrs
    attr_reader :definitions, :entities, :selection, :ops
    def initialize; @definitions = Definitions.new; @entities = Entities.new; @selection = []; @ops = []; end
    def edit_transform; Geom::Transformation.new; end
    def start_operation(*a); @ops << [:start, a[0]]; end
    def commit_operation; @ops << :commit; end
    def abort_operation; @ops << :abort; end
    def active_view
      v = Object.new
      def v.camera; Cam.new(Geom::Vector3d.new(1, 0, 0), Geom::Point3d.new(0, -1000, 0)); end
      v
    end
  end

  Cam = Struct.new(:xaxis, :eye)
  @model = Model.new
  class << self
    attr_accessor :model, :status_text
    def active_model; @model; end
    def read_default(*a); a[2]; end
    def write_default(*); end
    def register_extension(*); true; end
  end
end

module UI
  @boxes = []
  class << self
    attr_reader :boxes
    def messagebox(msg, *_); @boxes << msg; 6; end
    def menu(*); Menu.new; end
  end
  class Command
    attr_accessor :small_icon, :large_icon, :tooltip, :status_bar_text
    def initialize(*); end
  end
  class Toolbar
    def initialize(*); end
    def add_item(*); end
    def show; end
    def restore; end
  end
  class Menu
    def add_submenu(*); Menu.new; end
    def add_item(*); end
    def add_separator; end
  end
end
MB_YESNO = 4
IDYES = 6

def file_loaded?(*); false; end
def file_loaded(*); end
