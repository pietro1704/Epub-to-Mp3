# frozen_string_literal: true

require 'minitest/autorun'
require 'tmpdir'
require 'yaml'
require_relative 'ci_mac_hang_watch'

class CiMacHangWatchTest < Minitest::Test
  def setup
    @root = Dir.mktmpdir
    @log = File.join(@root, 'macos-prefs.log')
    @sampled = []
    @stopped = []
    @watch = CiMacHangWatch.new(log: @log, output: File.join(@root, 'hangs'),
                                sampler: ->(test, file) { @sampled << [test, File.basename(file)] },
                                stopper: ->(test) { @stopped << test })
  end

  def teardown = FileUtils.remove_entry(@root)

  def log(name, event) = File.write(@log, "Test Case '-[App.Suite #{name}]' #{event}.\n", mode: 'a')

  def test_a_stuck_test_is_sampled_once_and_then_the_run_is_stopped
    assert_nil @watch.check(0)
    log('testOne', 'started')
    assert_nil @watch.check(10)
    assert_nil @watch.check(129)
    assert_empty @sampled
    # Other output does not mean that the test moved on.
    File.write(@log, "MADService: error \xFF\n", mode: 'a')
    assert_nil @watch.check(130)
    assert_nil @watch.check(669)
    assert_equal [['-[App.Suite testOne]', 'hang--App-Suite-testOne-.txt']], @sampled
    assert_empty @stopped
    assert_equal :stopped, @watch.check(670)
    assert_equal ['-[App.Suite testOne]'], @stopped
  end

  def test_tests_that_move_on_are_left_alone
    log('testOne', 'started')
    @watch.check(0)
    log('testOne', 'passed (1.0 seconds)')
    log('testTwo', 'started')
    @watch.check(119)
    @watch.check(238)
    log('testTwo', 'failed (2.0 seconds)')
    assert_nil @watch.check(10_000)
    assert_nil @watch.check(20_000)
    assert_empty @sampled
    assert_empty @stopped
  end

  def test_the_mac_job_runs_the_watch_only_around_the_tests
    workflow = YAML.load_file(File.expand_path('../.github/workflows/faber-integration.yml', __dir__))
    step = workflow.fetch('jobs').fetch('macos-preferences').fetch('steps')
                   .find { |item| item['name'] == 'Run real macOS preference and installation XCTest' }
    run = step.fetch('run')
    started = run.index('scripts/ci_mac_hang_watch.rb ../../.reports/tts-preferences/macos-prefs.log ' \
                        '../../.reports/tts-preferences/hangs &')
    refute_nil started
    assert_operator started, :>, run.index('xcodebuild build-for-testing')
    assert_operator started, :<, run.index('xcodebuild test-without-building')
    assert_includes run, "trap 'kill \"$hang_watch\" 2>/dev/null || true' EXIT"
  end
end
