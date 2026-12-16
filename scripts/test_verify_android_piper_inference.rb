#!/usr/bin/env ruby
# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'minitest/autorun'
require 'open3'
require 'rbconfig'
require 'shellwords'
require 'tmpdir'

class AndroidInferenceRunnerTest < Minitest::Test
  def setup
    @directory = Dir.mktmpdir('android runner ')
    @root = File.join(@directory, 'project with spaces')
    @bin = File.join(@directory, 'bin')
    FileUtils.mkdir_p([File.join(@root, 'scripts'), File.join(@root, 'flutter_app'), @bin])
    @script = File.join(@root, 'scripts', 'verify_android_piper_inference.sh')
    FileUtils.cp(File.join(__dir__, 'verify_android_piper_inference.sh'), @script)
    @calls = File.join(@directory, 'calls.json')
    @adb_calls = File.join(@directory, 'adb-calls.jsonl')
    File.write(File.join(@bin, 'adb'), <<~RUBY)
      #!#{RbConfig.ruby}
      require 'json'
      File.open(ENV.fetch('TEST_ANDROID_ADB_CALLS'), 'a') { |file| file.puts(JSON.generate(ARGV)) }
      properties = {
        'ro.build.version.sdk' => '35',
        'ro.product.cpu.abilist' => ENV.fetch('TEST_ANDROID_ABIS', 'x86_64,arm64-v8a'),
        'ro.dalvik.vm.native.bridge' => ENV.fetch('TEST_ANDROID_BRIDGE', 'libndk_translation.so'),
        'ro.dalvik.vm.isa.arm64' => 'x86_64',
        'ro.product.cpu.abi' => 'x86_64'
      }
      case ARGV.join(' ')
      when 'devices -l' then puts 'List of devices attached'
      when '-s emulator-5554 get-state'
        reconnected = File.read(ENV.fetch('TEST_ANDROID_ADB_CALLS')).include?('"reconnect"')
        puts reconnected && ENV['TEST_ANDROID_RECOVERS'] ? 'device' : ENV.fetch('TEST_ANDROID_STATE', 'device')
      when 'reconnect offline' then puts 'reconnecting emulator-5554'
      when /logcat/ then puts 'FAKE_LOGCAT_LINE'
      else puts properties.fetch(ARGV.last)
      end
    RUBY
    File.write(File.join(@bin, 'mise'), <<~RUBY)
      #!#{RbConfig.ruby}
      require 'json'
      File.write(ENV.fetch('TEST_ANDROID_CALLS'), JSON.generate({cwd: Dir.pwd, argv: ARGV}))
      counter = ENV.fetch('TEST_ANDROID_CALLS') + '.count'
      File.open(counter, 'a') { |file| file.puts('drive') }
      attempt = File.readlines(counter).length
      sleep 8 if attempt <= Integer(ENV.fetch('TEST_ANDROID_HANGS', '0'))
      puts ENV.fetch('TEST_ANDROID_MARKER', "ANDROID_JNI_JOB_IDENTITY: defaults=2 distinct=true state=failed audio=none\\nANDROID_FABER_ABI_TRANSLATION: model=pt_BR-faber-medium")
      exit 0 if attempt > Integer(ENV.fetch('TEST_ANDROID_FAILURES', '99'))
      exit Integer(ENV.fetch('TEST_ANDROID_EXIT', '0'))
    RUBY
    FileUtils.chmod(0o755, Dir.glob(File.join(@bin, '*')))
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  def invoke(mode: nil, **environment)
    # The emulator action invokes each input line through sh -c, not Bash.
    command = ['bash', @script]
    command << mode unless mode.nil?
    Open3.capture3({ 'PATH' => "#{@bin}:#{ENV.fetch('PATH')}", 'TEST_ANDROID_CALLS' => @calls,
                    'TEST_ANDROID_ADB_CALLS' => @adb_calls,
                    'ANDROID_RECONNECT_TIMEOUT_SECONDS' => '1' }.merge(environment),
                   '/bin/sh', '-c', command.shelljoin, chdir: @directory)
  end

  def test_action_shell_preserves_bash_state_and_the_flutter_project
    output, error, status = invoke
    assert status.success?, error
    assert_includes output, 'ANDROID_ARM64_ABI_TRANSLATION: api=35'
    call = JSON.parse(File.read(@calls))
    assert_equal File.join(@root, 'flutter_app'), call.fetch('cwd')
    assert_equal %w[exec -- flutter drive], call.fetch('argv').first(4)
    assert_includes call.fetch('argv'), '--use-application-binary=build/app/outputs/flutter-apk/app-debug.apk'
    assert_includes call.fetch('argv'), '--target=integration_test/android_piper_inference_test.dart'
    assert File.exist?(File.join(@root, '.reports/tts-preferences/android-inference.log'))
  end

  def test_flutter_failure_propagates_through_tee_even_with_a_success_marker
    _output, _error, status = invoke('TEST_ANDROID_EXIT' => '23')
    assert_equal 23, status.exitstatus
  end

  def diagnostics
    File.join(@root, '.reports/tts-preferences/android-diagnostics.log')
  end

  def test_flutter_failure_records_device_diagnostics
    output, _error, status = invoke('TEST_ANDROID_EXIT' => '23')
    assert_equal 23, status.exitstatus
    assert_includes output, 'ANDROID_DIAGNOSTICS: adbState=device'
    assert_includes File.read(diagnostics), 'FAKE_LOGCAT_LINE'
  end

  def test_offline_device_diagnostics_never_wait_on_logcat
    output, _error, status = invoke('TEST_ANDROID_EXIT' => '23', 'TEST_ANDROID_STATE' => 'offline')
    assert_equal 23, status.exitstatus
    assert_includes output, 'ANDROID_DIAGNOSTICS: adbState=offline'
    refute File.readlines(@adb_calls).any? { |line| line.include?('logcat') }
  end

  def drive_attempts
    File.readlines("#{@calls}.count").length
  end

  # Post-merge run 49681720053 waited 75 minutes for a VM Service that never answered.
  def test_hung_drive_is_stopped_diagnosed_and_retried_once
    output, error, status = invoke('TEST_ANDROID_HANGS' => '1', 'ANDROID_DRIVE_TIMEOUT_SECONDS' => '3')
    assert status.success?, error
    assert_equal 2, drive_attempts
    assert_includes output, 'ANDROID_DIAGNOSTICS: adbState=device'
    assert_includes File.read(diagnostics), 'FAKE_LOGCAT_LINE'
  end

  def test_second_hang_fails_without_a_third_attempt
    _output, _error, status = invoke('TEST_ANDROID_HANGS' => '2', 'ANDROID_DRIVE_TIMEOUT_SECONDS' => '3')
    assert_equal 124, status.exitstatus
    assert_equal 2, drive_attempts
  end

  def test_real_test_failure_is_never_retried
    _output, _error, status = invoke('TEST_ANDROID_EXIT' => '23')
    assert_equal 23, status.exitstatus
    assert_equal 1, drive_attempts
  end

  # Post-merge run 49767829787: the emulator went offline right after the APK install and no test ran.
  def test_drive_lost_to_an_offline_emulator_is_retried_once_after_it_returns
    output, error, status = invoke('TEST_ANDROID_EXIT' => '1', 'TEST_ANDROID_FAILURES' => '1',
                                   'TEST_ANDROID_STATE' => 'offline', 'TEST_ANDROID_RECOVERS' => '1')
    assert status.success?, error
    assert_equal 2, drive_attempts
    assert_includes output, 'ANDROID_DIAGNOSTICS: adbState=offline'
    assert_includes output, '::warning::The emulator went offline'
  end

  def test_second_loss_of_the_emulator_fails_without_a_third_attempt
    _output, _error, status = invoke('TEST_ANDROID_EXIT' => '1', 'TEST_ANDROID_STATE' => 'offline',
                                     'TEST_ANDROID_RECOVERS' => '1')
    assert_equal 1, status.exitstatus
    assert_equal 2, drive_attempts
  end

  def test_emulator_that_never_returns_is_not_retried
    _output, _error, status = invoke('TEST_ANDROID_EXIT' => '1', 'TEST_ANDROID_STATE' => 'offline')
    assert_equal 1, status.exitstatus
    assert_equal 1, drive_attempts
  end

  def test_reported_test_failure_is_not_retried_even_when_the_emulator_is_offline
    _output, _error, status = invoke('TEST_ANDROID_EXIT' => '1', 'TEST_ANDROID_STATE' => 'offline',
                                     'TEST_ANDROID_RECOVERS' => '1', 'TEST_ANDROID_MARKER' => 'Some tests failed.')
    assert_equal 1, status.exitstatus
    assert_equal 1, drive_attempts
  end

  def test_success_records_no_diagnostics
    _output, error, status = invoke
    assert status.success?, error
    refute File.exist?(diagnostics)
  end

  def test_missing_success_marker_cannot_report_success
    _output, _error, status = invoke('TEST_ANDROID_MARKER' => 'No inference result')
    refute status.success?
  end

  def test_identity_mode_requires_no_faber_marker_and_uses_the_same_target
    output, error, status = invoke(mode: 'identity',
                                  'TEST_ANDROID_MARKER' => 'ANDROID_JNI_JOB_IDENTITY: defaults=2 distinct=true state=failed audio=none')
    assert status.success?, error
    assert_includes output, 'ANDROID_JNI_JOB_IDENTITY:'
    refute_includes output, 'ANDROID_FABER_ABI_TRANSLATION:'
    assert_includes JSON.parse(File.read(@calls)).fetch('argv'), '--target=integration_test/android_piper_inference_test.dart'
  end

  def test_full_mode_requires_identity_even_when_faber_passes
    _output, _error, status = invoke(mode: 'full',
                                   'TEST_ANDROID_MARKER' => 'ANDROID_FABER_ABI_TRANSLATION: model=pt_BR-faber-medium')
    refute status.success?
  end

  def test_full_mode_requires_faber_even_when_identity_passes
    _output, _error, status = invoke(mode: 'full',
                                   'TEST_ANDROID_MARKER' => 'ANDROID_JNI_JOB_IDENTITY: defaults=2 distinct=true state=failed audio=none')
    refute status.success?
  end

  def test_identity_mode_rejects_faber_without_identity
    _output, _error, status = invoke(mode: 'identity',
                                   'TEST_ANDROID_MARKER' => 'ANDROID_FABER_ABI_TRANSLATION: model=pt_BR-faber-medium')
    refute status.success?
  end

  def test_identity_mode_preserves_flutter_failure_despite_identity_marker
    _output, _error, status = invoke(mode: 'identity', 'TEST_ANDROID_EXIT' => '23')
    assert_equal 23, status.exitstatus
  end

  def test_unknown_mode_stops_before_adb_or_flutter
    ['arbitrary-target', ''].each do |mode|
      _output, error, status = invoke(mode: mode)
      assert_equal 64, status.exitstatus
      assert_includes error, 'Unknown Android verification mode.'
      refute File.exist?(@adb_calls)
      refute File.exist?(@calls)
    end
  end

  def test_unsupported_abi_stops_before_flutter
    _output, error, status = invoke('TEST_ANDROID_ABIS' => 'x86_64')
    refute status.success?
    assert_includes error, 'ARM64 ABI is unavailable'
    refute File.exist?(@calls)
  end

  def test_wrong_translation_bridge_stops_before_flutter
    _output, _error, status = invoke('TEST_ANDROID_BRIDGE' => 'unexpected.so')
    refute status.success?
    refute File.exist?(@calls)
  end
end
