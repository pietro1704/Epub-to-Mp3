#!/usr/bin/env ruby
# frozen_string_literal: true

# USER-INPUT-GUARD (Pietro's rule, 2026-12-13): UI automation on a physical device pauses as soon as
# a touch of the OWNER is seen and resumes by itself after 30 s without any input of his.
# `getevent` on the touchscreen (and pen) sees only physical input: `adb shell input` and UIAutomator
# do not go through /dev/input, so the automation's own taps never pause it.
#
#   ruby scripts/device_farm/user_input_guard.rb watch SERIAL           # run beside the automation
#   ruby scripts/device_farm/user_input_guard.rb wait SERIAL            # block until the owner is idle
#   ruby scripts/device_farm/user_input_guard.rb adb SERIAL -- shell input tap 10 10   # wait, then run
#
# The watcher logs PAUSED_FOR_USER on the first owner input and RESUMED after IDLE_SECONDS of
# silence, and keeps the time of the last input in STATE/user_input_<serial>.last for `wait`.
require 'fileutils'
require 'open3'
require 'tmpdir'

module UserInputGuard
  IDLE_SECONDS = Float(ENV.fetch('USER_INPUT_IDLE_SECONDS', '30'))
  STATE_DIR = ENV.fetch('DEVICE_FARM_STATE', File.join(Dir.tmpdir, 'epub2mp3-device-farm'))
  PHYSICAL_INPUT = /touchscreen|e-pen|touchpad/i

  # Pure state machine: the owner is "present" from an input until IDLE_SECONDS without one.
  class Presence
    attr_reader :last_input

    def initialize(idle_seconds: IDLE_SECONDS)
      @idle_seconds = idle_seconds
      @last_input = nil
      @paused = false
    end

    # Returns :paused_for_user when this input starts a pause, else nil.
    def input!(now)
      @last_input = now
      return nil if @paused

      @paused = true
      :paused_for_user
    end

    def paused?(now = nil)
      return false unless @last_input

      now.nil? ? @paused : (now - @last_input) < @idle_seconds
    end

    # Returns :resumed once, when the silence reaches the idle time.
    def tick(now)
      return nil unless @paused && (now - @last_input) >= @idle_seconds

      @paused = false
      :resumed
    end

    def remaining(now)
      @last_input ? [@idle_seconds - (now - @last_input), 0.0].max : 0.0
    end
  end

  # Does a `getevent -l` line come from a finger or a pen on the glass?
  def self.physical_event?(line)
    line.match?(/EV_ABS\s+ABS_MT_|EV_KEY\s+BTN_TOUCH|EV_KEY\s+BTN_TOOL_PEN|EV_ABS\s+ABS_(X|Y|PRESSURE)\b/)
  end

  # Input device paths whose `getevent -pl` name is a touchscreen, a pen or a touchpad.
  def self.device_paths(getevent_pl)
    paths = []
    path = nil
    getevent_pl.each_line do |line|
      if (m = line.match(%r{\Aadd device \d+: (/dev/input/event\d+)}))
        path = m[1]
      elsif path && (m = line.match(/name:\s+"([^"]*)"/))
        paths << path if m[1].match?(PHYSICAL_INPUT)
        path = nil
      end
    end
    paths
  end

  def self.safe(serial)
    serial.gsub(/[^A-Za-z0-9._-]/, '_')
  end

  def self.last_path(serial)
    File.join(STATE_DIR, "user_input_#{safe(serial)}.last")
  end

  def self.log_path
    File.join(STATE_DIR, 'user_input_guard.log')
  end

  def self.log(serial, message, now = Time.now)
    FileUtils.mkdir_p(STATE_DIR)
    line = "#{now.utc.strftime('%FT%TZ')} #{message} #{serial}"
    File.open(log_path, 'a') { |f| f.puts(line) }
    puts line
    $stdout.flush
  end

  # Seconds of silence of the owner according to the watcher's file; nil when never seen.
  def self.idle_for(serial, now = Time.now.to_f)
    stamp = File.read(last_path(serial)).to_f
    stamp.zero? ? nil : now - stamp
  rescue Errno::ENOENT
    nil
  end

  # Blocks until the owner has been idle for IDLE_SECONDS. Returns the seconds waited.
  def self.wait_idle(serial, poll: 1.0, clock: -> { Time.now.to_f }, sleeper: ->(s) { sleep(s) })
    started = clock.call
    paused_logged = false
    loop do
      idle = idle_for(serial, clock.call)
      break if idle.nil? || idle >= IDLE_SECONDS

      unless paused_logged
        log(serial, 'PAUSED_FOR_USER (automation waiting)')
        paused_logged = true
      end
      sleeper.call([poll, IDLE_SECONDS - idle].min)
    end
    log(serial, 'RESUMED (automation continues)') if paused_logged
    clock.call - started
  end

  def self.adb(serial, *args)
    Open3.capture2e('adb', '-s', serial, *args)
  end

  def self.watch(serial)
    FileUtils.mkdir_p(STATE_DIR)
    paths = device_paths(adb(serial, 'shell', 'getevent', '-pl').first)
    abort "no touchscreen found on #{serial}" if paths.empty?
    presence = Presence.new
    mutex = Mutex.new
    log(serial, "WATCHING #{paths.join(',')}")
    ticker = Thread.new do
      loop do
        sleep 0.5
        mutex.synchronize { log(serial, 'RESUMED') if presence.tick(Time.now.to_f) }
      end
    end
    Open3.popen2e('adb', '-s', serial, 'shell', 'getevent', '-l', *paths) do |_in, out, _wait|
      out.each_line do |line|
        next unless physical_event?(line)

        now = Time.now.to_f
        mutex.synchronize do
          File.write(last_path(serial), now.to_s)
          log(serial, 'PAUSED_FOR_USER') if presence.input!(now) == :paused_for_user
        end
      end
    end
    ticker.kill
  end
end

if $PROGRAM_NAME == __FILE__
  command, serial = ARGV.shift, ARGV.shift
  case command
  when 'watch' then UserInputGuard.watch(serial)
  when 'wait' then UserInputGuard.wait_idle(serial)
  when 'adb'
    ARGV.shift if ARGV.first == '--'
    UserInputGuard.wait_idle(serial)
    exec('adb', '-s', serial, *ARGV)
  else
    warn 'usage: user_input_guard.rb watch SERIAL | wait SERIAL | adb SERIAL -- ARGS'
    exit 2
  end
end
