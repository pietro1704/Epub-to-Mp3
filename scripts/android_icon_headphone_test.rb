# frozen_string_literal: true

# The Android adaptive foreground must carry the headphone arc over the book, like the iOS icon.
#   ruby scripts/android_icon_headphone_test.rb
require 'minitest/autorun'

class AndroidIconHeadphoneTest < Minitest::Test
  RES = File.expand_path('../flutter_app/android/app/src/main/res', __dir__)

  # Opaque pixels in the band above the book, centered (the book top starts below ~36% height).
  def arc_pixels(path)
    out = `magick #{path} -gravity North -crop 40%x24%+0+0 +repage -alpha extract -format %[fx:mean] info: 2>/dev/null`
    out.to_f
  end

  def test_every_density_has_the_arc_above_the_book
    Dir.glob("#{RES}/drawable-*/ic_launcher_foreground.png").each do |png|
      assert_operator arc_pixels(png), :>, 0.03, "#{png} lacks the headphone arc"
    end
  end
end
