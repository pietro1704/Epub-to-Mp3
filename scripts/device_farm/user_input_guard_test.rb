# frozen_string_literal: true

#   ruby scripts/device_farm/user_input_guard_test.rb
require 'minitest/autorun'
require 'tmpdir'

ENV['DEVICE_FARM_STATE'] = Dir.mktmpdir('guard-state')
ENV['USER_INPUT_IDLE_SECONDS'] = '30'
require_relative 'user_input_guard'

class UserInputGuardTest < Minitest::Test
  def setup
    @presence = UserInputGuard::Presence.new
  end

  def test_an_owner_input_pauses_once_and_resumes_after_thirty_quiet_seconds
    assert_equal :paused_for_user, @presence.input!(100.0)
    assert_nil @presence.input!(110.0), 'a second input does not log a second pause'
    assert_nil @presence.tick(139.9)
    assert @presence.paused?(139.9)
    assert_equal :resumed, @presence.tick(140.0)
    assert_nil @presence.tick(141.0)
    refute @presence.paused?(141.0)
  end

  def test_each_input_restarts_the_thirty_seconds
    @presence.input!(0.0)
    @presence.input!(25.0)
    assert_nil @presence.tick(54.0)
    assert_equal :resumed, @presence.tick(55.0)
  end

  def test_only_physical_touch_lines_count
    assert UserInputGuard.physical_event?('/dev/input/event10: EV_ABS       ABS_MT_TRACKING_ID   0000001f')
    assert UserInputGuard.physical_event?('/dev/input/event10: EV_KEY       BTN_TOUCH            DOWN')
    refute UserInputGuard.physical_event?('/dev/input/event10: EV_SYN       SYN_REPORT           00000000')
    refute UserInputGuard.physical_event?('/dev/input/event1: EV_KEY       KEY_POWER            DOWN')
  end

  def test_finds_touchscreen_and_pen_devices_only
    listing = <<~PL
      add device 1: /dev/input/event11
        name:     "sec_touchpad"
      add device 2: /dev/input/event10
        name:     "sec_touchscreen"
      add device 3: /dev/input/event1
        name:     "s2mpu15-power-keys"
      add device 4: /dev/input/event9
        name:     "sec_e-pen"
    PL
    assert_equal %w[/dev/input/event11 /dev/input/event10 /dev/input/event9], UserInputGuard.device_paths(listing)
  end

  def test_wait_blocks_while_the_owner_is_present_then_continues
    serial = 'test-serial'
    clock = [1000.0]
    File.write(UserInputGuard.last_path(serial), '990.0')
    slept = []
    waited = UserInputGuard.wait_idle(
      serial, clock: -> { clock[0] },
      sleeper: ->(s) { slept << s; clock[0] += s }
    )
    assert_in_delta 20.0, waited, 1.01, 'the owner touched 10 s ago: 20 s remain'
    refute_empty slept
    log = File.read(UserInputGuard.log_path)
    assert_includes log, 'PAUSED_FOR_USER'
    assert_includes log, 'RESUMED'
  end

  def test_wait_does_not_block_without_any_owner_input
    assert_in_delta 0.0, UserInputGuard.wait_idle('never-touched', clock: -> { 5.0 }), 0.001
  end
end
