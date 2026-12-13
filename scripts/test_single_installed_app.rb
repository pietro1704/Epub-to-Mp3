# frozen_string_literal: true

require "minitest/autorun"
require_relative "single_installed_app"

class SingleInstalledAppTest < Minitest::Test
  INSTALLED = SingleInstalledApp::INSTALLED

  def registry(*paths) = paths.map { |path| "path:                       #{path} (0x1a2b)\n" }.join

  def test_a_registered_build_product_is_a_second_copy
    copies = SingleInstalledApp.mac_copies("#{INSTALLED}\n", registry(INSTALLED, "/w/.build/EpubToMp3.app"))
    ok, message = SingleInstalledApp.verdict(copies, expected: INSTALLED)
    refute ok
    assert_includes message, "/w/.build/EpubToMp3.app"
  end

  def test_test_runners_and_iphone_placeholders_are_not_copies
    others = registry(INSTALLED, "/w/EpubToMp3UITests-Runner.app",
                      "/Users/x/Library/Daemon Containers/1/Data/com.pietrocode.epubtomp3-1/EpubToMp3.app")
    assert_equal [INSTALLED], SingleInstalledApp.mac_copies("#{INSTALLED}\n", others)
  end

  def test_a_second_icon_with_the_same_name_fails_on_the_iphone
    apps = [{ "name" => "EpubToMp3", "bundleIdentifier" => SingleInstalledApp::BUNDLE_ID },
            { "name" => "EpubToMp3", "bundleIdentifier" => "com.example.old" },
            { "name" => "EpubToMp3UITests-Runner", "bundleIdentifier" => "com.example.runner" }]
    copies = SingleInstalledApp.ios_copies(JSON.generate("result" => { "apps" => apps }))
    assert_equal 2, copies.size
    refute SingleInstalledApp.verdict(copies).first
  end

  def test_an_empty_device_listing_warns_instead_of_claiming_one_copy
    ok, message = SingleInstalledApp.verdict([])
    assert ok
    assert_includes message, "WARNING"
  end

  def test_the_mac_must_keep_the_copy_in_applications
    refute SingleInstalledApp.verdict(["/w/EpubToMp3.app"], expected: INSTALLED).first
  end
end
