# frozen_string_literal: true

# The pause gate of macOS UI automation: only the owner's own input pauses it.
require "minitest/autorun"
require "tmpdir"

class MacHumanInputGateTest < Minitest::Test
  SOURCE = File.expand_path("mac_human_input_gate.swift", __dir__)

  def test_gate_rules
    skip "needs macOS and swiftc" unless RUBY_PLATFORM.include?("darwin")
    Dir.mktmpdir do |dir|
      binary = File.join(dir, "gate")
      assert system("xcrun", "swiftc", SOURCE, "-o", binary), "gate does not compile"
      assert system(binary, "self-test"), "gate rules failed"
    end
  end
end
