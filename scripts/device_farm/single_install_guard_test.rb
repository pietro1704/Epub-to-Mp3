# frozen_string_literal: true

#   ruby scripts/device_farm/single_install_guard_test.rb
require 'minitest/autorun'
require_relative 'single_install_guard'

class SingleInstallGuardTest < Minitest::Test
  G = SingleInstallGuard

  def test_one_release_package_passes
    assert_empty G.android_problems("package:com.android.chrome\npackage:#{G::APP_PACKAGE}\n")
  end

  def test_verification_debug_and_profile_variants_fail
    listing = %w[.verification .debug .profile].map { |s| "package:#{G::APP_PACKAGE}#{s}\n" }.join + "package:#{G::APP_PACKAGE}\n"
    assert_equal 3, G.android_problems(listing).length
  end

  def test_missing_app_fails
    refute_empty G.android_problems("package:com.android.chrome\n")
  end

  def test_other_old_application_ids_fail
    assert_includes G.android_problems("package:#{G::APP_PACKAGE}\npackage:com.epubtomp3.flutter_app\n"),
                    'extra package com.epubtomp3.flutter_app'
  end

  def test_linux_one_launcher_one_dir_passes
    assert_empty G.linux_problems([['/h/a/com.epubtomp3.flutter_app.desktop', 'Name=EpubToMp3']], ['/h/.local/opt/epubtomp3'])
  end

  def test_linux_second_launcher_or_dir_fails
    two = [['/h/a/x.desktop', 'Name=EpubToMp3'], ['/usr/share/applications/y.desktop', 'Exec=/opt/epubtomp3/app']]
    assert_equal 2, G.linux_problems(two, ['/h/.local/opt/epubtomp3', '/h/.local/opt/epubtomp3-old']).length
  end
end
