# frozen_string_literal: true

require 'fileutils'

# Watches the macOS XCTest log. A test that stays open too long gets its app stack
# saved beside the log (xcodebuild can lose its own spindump by hanging while it
# closes the result bundle), and a run that never moves on is ended early instead
# of holding the job until its time limit.
class CiMacHangWatch
  EVENT = /Test Case '([^'\n]+)' (started|passed|failed)/

  def initialize(log:, output:, sample_after: 120, stop_after: 660,
                 sampler: method(:sample_app), stopper: method(:stop_xcodebuild))
    @log = log
    @output = output
    @sample_after = sample_after
    @stop_after = stop_after
    @sampler = sampler
    @stopper = stopper
    @test = nil
  end

  # Returns :stopped once the run was ended, otherwise nil.
  def check(now)
    test = open_test
    if test != @test
      @test = test
      @since = now
      @sampled = false
    end
    return unless test

    waited = now - @since
    if waited >= @sample_after && !@sampled
      @sampled = true
      FileUtils.mkdir_p(@output)
      @sampler.call(test, File.join(@output, "hang-#{test.gsub(/[^A-Za-z0-9]+/, '-')[0, 150]}.txt"))
    end
    return unless waited >= @stop_after

    @stopper.call(test)
    :stopped
  end

  private

  def open_test
    return unless File.file?(@log)

    last = File.read(@log, encoding: 'UTF-8').scrub.scan(EVENT).last
    last[0] if last && last[1] == 'started'
  end

  def sample_app(test, file)
    warn "ci_mac_hang_watch: #{test} is still running; saving the app stack to #{file}"
    system('sample', 'EpubToMp3', '5', '-mayDie', '-file', file)
  end

  def stop_xcodebuild(test)
    warn "::error::#{test} never finished; ending xcodebuild"
    system('pkill', '-TERM', '-x', 'xcodebuild')
    sleep 20
    system('pkill', '-KILL', '-x', 'xcodebuild')
  end
end

if $PROGRAM_NAME == __FILE__
  log, output = ARGV
  abort 'Usage: ci_mac_hang_watch.rb LOG OUTPUT_DIR' unless log && output
  watch = CiMacHangWatch.new(log: log, output: output)
  sleep 5 until watch.check(Process.clock_gettime(Process::CLOCK_MONOTONIC)) == :stopped
end
