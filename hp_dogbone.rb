# encoding: UTF-8
require 'sketchup.rb'
require 'extensions.rb'

module HpDogbone
  remove_const(:VERSION) if const_defined?(:VERSION, false)
  VERSION = '2.12.6'.freeze

  unless file_loaded?(__FILE__)
    ex = SketchupExtension.new('HP Dogbone', 'hp_dogbone/main')
    ex.description = 'HP Dogbone: sinh mộng dương, layer mộng âm/dương cho tấm ván, ' \
                     'có tag riêng cho từng layer, chọn sâu trong group lồng nhau, ' \
                     'không phụ thuộc trục tọa độ.'
    ex.version   = VERSION
    ex.creator   = 'HP Dogbone'
    ex.copyright = '2026'
    Sketchup.register_extension(ex, true)
    file_loaded(__FILE__)
  end
end
