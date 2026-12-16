# frozen_string_literal: true

require 'minitest/autorun'

# PR scope skips the macOS suite for IOS*.swift changes and the iOS suite for
# Mac*.swift changes (ci.yml), so those app files must not compile on the other platform.
class ApplePlatformGuardsTest < Minitest::Test
  APP = File.expand_path('../ios/EpubToMp3/EpubToMp3', __dir__)
  GUARDS = { 'IOS' => '#if os(iOS)', 'Mac' => '#if os(macOS)' }.freeze

  def test_platform_named_app_files_are_wrapped_in_their_platform_guard
    GUARDS.each do |prefix, guard|
      files = Dir.glob("#{APP}/**/#{prefix}*.swift")
      refute_empty files, prefix
      unguarded = files.reject do |file|
        code = File.readlines(file, chomp: true).map(&:strip).reject { |line| line.empty? || line.start_with?('//') }
        code.first == guard && code.last == '#endif'
      end
      assert_empty unguarded.map { |file| File.basename(file) }.sort, "missing #{guard}"
    end
  end
end
