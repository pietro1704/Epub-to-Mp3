# frozen_string_literal: true
require 'minitest/autorun'
require 'tmpdir'
require 'fileutils'
require 'open3'
require 'rbconfig'
require_relative 'mac_validate'
require_relative 'test_bundle_onnxruntime_incremental'
require_relative 'test_bundle_espeak_incremental'
require_relative 'test_xcode_script_environment'

class MacValidateTest < Minitest::Test
  def setup
    @temporary = Dir.mktmpdir('mac validation with spaces ')
    @root = File.join(@temporary, 'checkout')
    @derived = File.join(@temporary, 'existing DerivedData')
    @app = File.join(@derived, 'Build/Products/Debug/EpubToMp3.app')
    @bin = File.join(@temporary, 'bin')
    @trace = File.join(@temporary, 'trace')
    FileUtils.mkdir_p([File.join(@root, 'ios/EpubToMp3/EpubToMp3'), File.join(@root, 'target/release'),
                       File.join(@app, 'Contents/MacOS'), @bin])
    File.write(File.join(@root, 'ios/EpubToMp3/EpubToMp3/App.swift'), 'source')
    %w[Cargo.toml Cargo.lock].each { |name| File.write(File.join(@root, name), name) }
    # Written after its inputs: a current library.
    File.write(File.join(@root, 'target/release/libconverter_ffi.dylib'), 'ffi')
    File.write(File.join(@app, 'Contents/MacOS/EpubToMp3'), 'app')
    %w[xcode-select xcodebuild uname codesign open xcrun pgrep].each do |name|
      File.write(File.join(@bin, name), <<~SH)
        #!/bin/sh
        echo '#{name}' "$@" >> "$MAC_VALIDATE_TEST_TRACE"
        case '#{name}' in
          xcode-select) echo /Applications/Xcode.app/Contents/Developer ;;
          xcodebuild) [ "$1" = -version ] || exit 88; echo Xcode-fixture ;;
          uname) echo x86_64 ;;
          xcrun) echo '{"devices":{}}' ;;
          pgrep) exit 1 ;;
          codesign) if [ "$1" = -d ]; then cat "$MAC_VALIDATE_TEST_ENTITLEMENTS"; fi ;;
        esac
      SH
      File.chmod(0o755, File.join(@bin, name))
    end
    @entitlements = File.join(@temporary, 'entitlements.plist')
    write_entitlements(%w[com.apple.security.app-sandbox com.apple.security.network.client
                          com.apple.security.files.user-selected.read-write])
    @environment = { 'PATH' => "#{@bin}:/usr/bin:/bin", 'MAC_VALIDATE_TEST_TRACE' => @trace,
                     'MAC_VALIDATE_TEST_ENTITLEMENTS' => @entitlements, 'DEVELOPER_DIR' => nil }
  end

  def teardown
    FileUtils.remove_entry(@temporary)
  end

  def invoke(mode, *extra)
    Open3.capture3(@environment, RbConfig.ruby, File.join(__dir__, 'mac_validate.rb'), mode,
                  '--project-root', @root, '--derived-data', @derived, *extra)
  end

  def with_environment
    previous = @environment.to_h { |key, _| [key, ENV[key]] }
    @environment.each { |key, value| ENV[key] = value }
    yield
  ensure
    previous.each { |key, value| value ? ENV[key] = value : ENV.delete(key) }
  end

  def receipt
    with_environment do
      File.write(File.join(@derived, 'mac-validation-Debug.json'), JSON.generate(
        'identity' => MacValidate.identity(@root, 'Debug'), 'products' => MacValidate.product_hashes(@app)))
    end
  end

  def test_debug_build_produces_a_signed_receipt_that_can_launch
    File.write(File.join(@bin, 'xcodegen'), "#!/bin/sh\nexit 0\n")
    File.chmod(0o755, File.join(@bin, 'xcodegen'))
    FileUtils.remove_entry(@derived)
    @environment['MAC_VALIDATE_TEST_EXECUTABLE'] = File.join(@app, 'Contents/MacOS/EpubToMp3')
    signature = File.join(@app, 'Contents', 'debug-signature-fixture')
    @environment['MAC_VALIDATE_TEST_SIGNATURE'] = signature
    File.write(File.join(@bin, 'xcodebuild'), <<~SH)
      #!/bin/sh
      echo xcodebuild "$@" >> "$MAC_VALIDATE_TEST_TRACE"
      if [ "$1" = -version ]; then echo Xcode-fixture; exit 0; fi
      allowed=0; identity=0; required=0; entitlements=0
      for argument in "$@"; do
        case "$argument" in
          CODE_SIGNING_ALLOWED=YES) allowed=1 ;;
          CODE_SIGN_IDENTITY=-) identity=1 ;;
          CODE_SIGNING_REQUIRED=YES) required=1 ;;
          CODE_SIGN_ENTITLEMENTS=) entitlements=1 ;;
        esac
      done
      [ "$allowed$identity$required$entitlements" = 1111 ] || exit 65
      mkdir -p "$(dirname "$MAC_VALIDATE_TEST_EXECUTABLE")"
      echo app > "$MAC_VALIDATE_TEST_EXECUTABLE"
      echo signed > "$MAC_VALIDATE_TEST_SIGNATURE"
    SH
    File.write(File.join(@bin, 'codesign'), "#!/bin/sh\ntest -f \"$MAC_VALIDATE_TEST_SIGNATURE\"\n")
    _out, error, status = invoke('build')
    assert status.success?, error
    assert File.file?(File.join(@derived, 'mac-validation-Debug.json'))
    _out, error, status = invoke('gui')
    assert status.success?, error
    assert_includes File.read(@trace), "open -n #{@app} --args -uiTestIsolatedSettings"
  end

  # MAC-VALIDATE-STALE-DYLIB: the build embeds target/release as found, so a
  # converter older than its Rust sources produced an app without export.
  # project.yml sets ENABLE_APP_SANDBOX[sdk=macosx*]=YES; empty CODE_SIGN_ENTITLEMENTS does not undo it.
  def test_debug_validation_build_disables_the_app_sandbox_and_release_keeps_the_project_setting
    assert_includes MacValidate.build_command(@derived, 'Debug'), 'ENABLE_APP_SANDBOX=NO'
    refute MacValidate.build_command(@derived, 'Release').any? { |argument| argument.start_with?('ENABLE_APP_SANDBOX') }
  end

  def test_build_refuses_a_converter_dylib_older_than_its_rust_sources
    File.write(File.join(@bin, 'xcodegen'), "#!/bin/sh\nexit 0\n")
    File.chmod(0o755, File.join(@bin, 'xcodegen'))
    File.write(File.join(@bin, 'xcodebuild'), <<~SH)
      #!/bin/sh
      echo xcodebuild "$@" >> "$MAC_VALIDATE_TEST_TRACE"
      if [ "$1" = -version ]; then echo Xcode-fixture; fi
      exit 0
    SH
    built = Time.now - 600
    %w[target/release/libconverter_ffi.dylib Cargo.toml Cargo.lock].each do |relative|
      File.utime(built, built, File.join(@root, relative))
    end
    %w[crates/converter-ffi/src/lib.rs crates/converter-core/src/export.rs native/piper-runtime/src/lib.rs].each do |relative|
      source = File.join(@root, relative)
      FileUtils.mkdir_p(File.dirname(source))
      File.write(source, 'newer than the dylib')
      _out, error, status = invoke('build')
      refute status.success?, "#{relative} is newer than the dylib"
      assert_includes error, relative
      assert_includes error, 'mise run converter-ffi:build'
      refute_match(/-jobs/, File.read(@trace))
      refute File.exist?(File.join(@derived, 'mac-validation-Debug.json'))
      File.utime(built - 60, built - 60, source)
    end
    # Files the library does not compile never block the build.
    %w[crates/converter-ffi/tests/export.rs crates/converter-server/src/main.rs].each do |relative|
      source = File.join(@root, relative)
      FileUtils.mkdir_p(File.dirname(source))
      File.write(source, 'not part of the dylib')
    end
    _out, error, status = invoke('build')
    assert status.success?, error
  end

  def test_inspection_of_legacy_product_is_read_only_and_does_not_build
    out, error, status = invoke('inspect')
    assert status.success?, error
    assert_equal false, JSON.parse(out).fetch('compatible')
    refute File.exist?(File.join(@derived, 'mac-validation-Debug.json'))
    refute_match(/open|codesign|build$/, File.read(@trace))
  end

  def test_verified_product_launches_normal_gui_without_compilation
    receipt
    _out, error, status = invoke('gui')
    assert status.success?, error
    assert_includes File.read(@trace), "open -n #{@app} --args -uiTestIsolatedSettings"
    refute_includes File.read(@trace), '-jobs'
  end

  def test_project_developer_override_defines_identity_instead_of_global_selection
    @environment['DEVELOPER_DIR'] = '/Applications/Xcode-16.4.0.app/Contents/Developer'
    receipt
    File.write(File.join(@bin, 'xcode-select'), "#!/bin/sh\necho /Global/Xcode26\n")
    out, error, status = invoke('inspect')
    assert status.success?, error
    assert_equal true, JSON.parse(out).fetch('compatible')
    @environment['DEVELOPER_DIR'] = '/Different/Developer'
    out, error, status = invoke('inspect')
    assert status.success?, error
    assert_equal false, JSON.parse(out).fetch('compatible')
  end

  def test_changed_source_binary_configuration_and_flags_each_refuse_gui
    changes = [
      -> { File.write(File.join(@root, 'ios/EpubToMp3/EpubToMp3/App.swift'), 'changed') },
      -> { File.write(File.join(@app, 'Contents/MacOS/EpubToMp3'), 'changed') },
      -> { @environment['OTHER_SWIFT_FLAGS'] = '-Ounchecked' },
      -> { File.write(File.join(@root, 'Cargo.lock'), 'changed') },
      -> { File.write(File.join(@bin, 'xcode-select'), "#!/bin/sh\necho /Different/Xcode\n") }
    ]
    changes.each do |change|
      receipt
      FileUtils.rm_f(@trace)
      change.call
      _out, error, status = invoke('gui')
      refute status.success?
      assert_includes error, 'identity unknown or changed'
      refute_includes File.read(@trace), 'open '
    end
    receipt
    _out, error, status = invoke('gui', '--configuration', 'Release')
    refute status.success?
    assert_includes error, 'identity unknown or changed'
  end

  def test_test_and_instruction_changes_do_not_invalidate_production_receipt
    receipt
    FileUtils.mkdir_p(File.join(@root, 'ios/EpubToMp3/EpubToMp3Tests'))
    File.write(File.join(@root, 'ios/EpubToMp3/EpubToMp3Tests/NewTest.swift'), 'new test')
    File.write(File.join(@root, 'ios/EpubToMp3/AGENTS.md'), 'local rules')
    out, error, status = invoke('inspect')
    assert status.success?, error
    assert_equal true, JSON.parse(out).fetch('compatible')
  end

  def test_changed_cached_runtime_invalidates_gui_identity_without_downloading
    runtime = File.join(@root, 'target/onnxruntime-macos-prebuilt/x86_64/lib/libonnxruntime.dylib')
    FileUtils.mkdir_p(File.dirname(runtime))
    File.write(runtime, 'original cached runtime')
    receipt
    FileUtils.rm_f(@trace)
    File.write(runtime, 'changed cached runtime')
    _out, error, status = invoke('gui')
    refute status.success?
    assert_includes error, 'identity unknown or changed'
    refute_includes File.read(@trace), 'open '
  end

  def write_entitlements(keys)
    body = keys.map { |key| "<key>#{key}</key><true/>" }.join
    File.write(@entitlements, %(<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>#{body}</dict></plist>))
  end

  # MAC-NO-NETWORK-ENTITLEMENT: a sandboxed app signed without outgoing network
  # cannot resolve DNS (NSURLError -1003), so Piper models never download.
  def test_sandboxed_app_without_network_client_is_refused_before_gui_launch
    receipt
    write_entitlements(%w[com.apple.security.app-sandbox com.apple.security.get-task-allow])
    _out, error, status = invoke('gui')
    refute status.success?
    assert_includes error, 'com.apple.security.network.client'
    refute_includes File.read(@trace), 'open '
  end

  def test_missing_entitlements_lists_network_client_only_for_sandboxed_apps
    sandboxed = %(<plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/></dict></plist>)
    assert_includes MacValidate.missing_entitlements(sandboxed), 'com.apple.security.network.client'
    granted = sandboxed.sub('</dict>', '<key>com.apple.security.network.client</key><true/>' \
                                       '<key>com.apple.security.files.user-selected.read-write</key><true/></dict>')
    assert_empty MacValidate.missing_entitlements(granted)
    assert_empty MacValidate.missing_entitlements('<plist version="1.0"><dict></dict></plist>')
  end

  def test_project_grants_outgoing_network_wherever_it_enables_the_mac_sandbox
    project = File.read(File.expand_path('../ios/EpubToMp3/project.yml', __dir__))
    assert_match(/"ENABLE_APP_SANDBOX\[sdk=macosx\*\]": YES/, project)
    assert_match(/"ENABLE_OUTGOING_NETWORK_CONNECTIONS\[sdk=macosx\*\]": YES/, project)
  end

  # `mise run mac:build` with MAC_BUILD_CONFIG=Debug signs with the Debug file,
  # so every sandboxed Mac app entitlements file must grant outgoing network.
  def test_every_sandboxed_app_entitlements_file_grants_outgoing_network
    resources = File.expand_path('../ios/EpubToMp3/EpubToMp3/Resources', __dir__)
    files = Dir.glob(File.join(resources, 'EpubToMp3*.entitlements')).reject { |path| path.end_with?('-iOS.entitlements') }
    assert_includes files.map { |path| File.basename(path) }, 'EpubToMp3-Debug.entitlements'
    files.each do |path|
      assert_empty MacValidate.missing_entitlements(File.read(path)), "#{File.basename(path)} lacks network.client"
    end
  end

  # MAC-LOCAL-INSTALL-NO-FILE-PANEL: without user-selected file access AppKit
  # refuses to display the open panel, so no book can be chosen.
  def test_sandboxed_app_without_user_selected_files_is_refused_before_gui_launch
    receipt
    write_entitlements(%w[com.apple.security.app-sandbox com.apple.security.network.client])
    _out, error, status = invoke('gui')
    refute status.success?
    assert_includes error, 'com.apple.security.files.user-selected.read-write'
    refute_includes File.read(@trace), 'open '
  end

  def test_project_grants_user_selected_files_to_the_sandboxed_mac_app
    project = File.read(File.expand_path('../ios/EpubToMp3/project.yml', __dir__))
    assert_match(/"ENABLE_USER_SELECTED_FILES\[sdk=macosx\*\]": readwrite/, project)
  end

  def test_signature_failure_prevents_gui_launch
    receipt
    FileUtils.rm_f(@trace)
    File.write(File.join(@bin, 'codesign'), "#!/bin/sh\nexit 42\n")
    _out, error, status = invoke('gui')
    refute status.success?
    assert_includes error, 'codesign failed'
    refute_includes File.read(@trace), 'open '
  end

  # Host guards were removed by owner decision (#1321): Simulator state no
  # longer refuses a launch, and validation never stops it.
  def test_running_simulator_does_not_refuse_gui_launch_or_get_stopped
    receipt
    FileUtils.rm_f(@trace)
    File.write(File.join(@bin, 'xcrun'), <<~SH)
      #!/bin/sh
      echo xcrun "$@" >> "$MAC_VALIDATE_TEST_TRACE"
      echo '{"devices":{"iOS":[{"state":"Booted"}]}}'
    SH
    _out, error, status = invoke('gui')
    assert status.success?, error
    trace = File.read(@trace)
    assert_includes trace, "open -n #{@app}"
    refute_match(/shutdown|kill/, trace)
  end

  # The unsandboxed validation build would read the real library, and without -n
  # `open` only activates a running copy and drops the arguments.
  def test_gui_always_launches_a_new_isolated_instance
    receipt
    FileUtils.rm_f(@trace)
    _out, error, status = invoke('gui')
    assert status.success?, error
    launches = File.readlines(@trace, chomp: true).grep(/\Aopen /)
    assert_equal ["open -n #{@app} --args -uiTestIsolatedSettings"], launches
  end

  def test_failed_guard_stops_build_without_writing_receipt
    with_environment do
      [75, 143].each do |exit_code|
        captured = nil
        original = NativeJob.method(:run)
        NativeJob.define_singleton_method(:run) { |**options| captured = options; exit_code }
        begin
          assert_equal exit_code, MacValidate.main(['build', '--project-root', @root, '--derived-data', @derived])
        ensure
          NativeJob.define_singleton_method(:run, original)
        end
        assert_equal 'build', captured.fetch(:phase)
        assert_equal @derived, captured.fetch(:build_dir)
        assert_equal '_build', captured.fetch(:command)[2]
        assert_equal [File.realpath(@root), @derived, 'Debug'], captured.fetch(:command).drop(3)
        refute File.exist?(File.join(@derived, 'mac-validation-Debug.json'))
      end
    end
  end

  def test_incompatible_packaging_checkout_is_rejected_before_mutation
    FileUtils.mkdir_p(File.join(@root, 'scripts'))
    File.write(File.join(@root, 'scripts/bundle_onnxruntime_apple.sh'), 'wrong script')
    FileUtils.mkdir_p(File.join(@app, 'Contents/Frameworks'))
    ffi = File.join(@app, 'Contents/Frameworks/libconverter_ffi.dylib')
    File.write(ffi, 'original')
    _out, error, status = invoke('package')
    refute status.success?
    assert_includes error, 'bundler differs'
    assert_equal 'original', File.read(ffi)
    refute_includes File.read(@trace), 'codesign'
  end
end
