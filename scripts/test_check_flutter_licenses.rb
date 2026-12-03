# frozen_string_literal: true

require "fileutils"
require "json"
require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"

class CheckFlutterLicensesTest < Minitest::Test
  SCRIPT = File.join(__dir__, "check_flutter_licenses.rb")
  MIT = "Permission is hereby granted, free of charge, to any person obtaining a copy"
  MPL = "Mozilla Public License Version 2.0 ... GNU Affero General Public License ... GNU General Public License"

  def setup
    @root = Dir.mktmpdir("flutter licenses ")
    @app = File.join(@root, "app")
    FileUtils.mkdir_p(File.join(@app, ".dart_tool"))
    @packages = []
  end

  def teardown = FileUtils.remove_entry(@root)

  def test_accepts_permissive_licenses_and_treats_mpl_as_mpl
    package("fine", MIT)
    package("dbus", MPL)
    out, status = run_script
    assert status.success?, out
    assert_includes out, "MIT=1"
    assert_includes out, "MPL-2.0=1"
  end

  def test_rejects_gpl_lgpl_unknown_and_missing_license_files
    package("copyleft", "GNU GENERAL PUBLIC LICENSE Version 3")
    package("lesser", "GNU LESSER GENERAL PUBLIC LICENSE Version 2.1")
    package("mystery", "do whatever")
    package("bare", nil)
    out, status = run_script
    refute status.success?
    %w[copyleft lesser mystery bare].each { |name| assert_includes out, name }
  end

  private

  def package(name, license)
    dir = File.join(@root, "cache", name)
    FileUtils.mkdir_p(dir)
    File.write(File.join(dir, "LICENSE"), license) if license
    @packages << { "name" => name, "rootUri" => "file://#{dir}" }
    File.write(File.join(@app, ".dart_tool/package_config.json"), JSON.generate("packages" => @packages))
  end

  def run_script
    out, err, status = Open3.capture3(RbConfig.ruby, SCRIPT, @app)
    ["#{out}#{err}", status]
  end
end
