# frozen_string_literal: true
require 'minitest/autorun'
require 'tmpdir'
require 'fileutils'
require 'open3'
require 'rbconfig'
require 'yaml'

# The Xcode build phases embed an existing converter-ffi dylib only when it was built
# from the current Rust sources; an older one is rebuilt, or the build is refused.
class ConverterFfiStaleDylibTest < Minitest::Test
  ROOT = File.expand_path(ENV.fetch('FFI_STALE_TEST_ROOT', File.expand_path('..', __dir__)))

  def setup
    @root = Dir.mktmpdir('ffi stale ')
    %w[scripts bin crates/core/src ios/EpubToMp3].each { |dir| FileUtils.mkdir_p(File.join(@root, dir)) }
    %w[ffi_prebuilt.rb bundle_converter_ffi_ios.sh check_converter_ffi_macos.sh].each do |name|
      source = File.join(ROOT, 'scripts', name)
      FileUtils.cp(source, path("scripts/#{name}")) if File.file?(source)
    end
    File.write(path('mise.toml'), "rust = \"1.0.0\"\n")
    File.write(path('.gitignore'), "target/\nbuild/\n")
    File.write(path('crates/core/src/lib.rs'), "// old\n")
    File.write(path('scripts/verify_converter_ffi_ios.sh'), "exit 0\n")
    executable('bin/codesign', "#!/bin/sh\nexit 0\n")
    # `mise exec -- cmd` runs cmd; `mise run TASK` records it and, when told to, builds and stamps.
    executable('bin/mise', <<~SH)
      #!/bin/sh
      [ "$1" = -C ] && shift 2
      if [ "$1" = exec ]; then shift 2; [ "$1" = ruby ] && { shift; exec "#{RbConfig.ruby}" "$@"; }; exec "$@"; fi
      echo "$2" >> "$FFI_TEST_TRACE"
      [ -n "$FFI_TEST_ENV" ] && printf '%s\\n%s\\n' "$SDKROOT" "${PATH%%:*}" > "$FFI_TEST_ENV"
      unset SDKROOT # the recorded SDK is fake; the git calls of the stamp need none
      [ -n "$FFI_TEST_BUILD_FAILS_TO_STAMP" ] && exit 0
      printf new > "$FFI_TEST_ARTIFACT"
      "#{RbConfig.ruby}" "#{path('scripts/ffi_prebuilt.rb')}" stamp "$FFI_TEST_TARGET" --root "#{@root}"
    SH
    system('git', '-C', @root, 'init', '-q', exception: true)
  end

  def teardown
    FileUtils.remove_entry(@root)
  end

  def path(relative) = File.join(@root, relative)

  def executable(relative, content)
    File.write(path(relative), content)
    File.chmod(0o755, path(relative))
  end

  # A dylib stamped from the old sources, then the sources move on.
  def stale_dylib(relative, target)
    FileUtils.mkdir_p(File.dirname(path(relative)))
    File.write(path(relative), 'old')
    system(RbConfig.ruby, path('scripts/ffi_prebuilt.rb'), 'stamp', target, '--root', @root, exception: true)
    File.write(path('crates/core/src/lib.rs'), "// new\n")
    @environment = {
      'PATH' => "#{path('bin')}:#{ENV.fetch('PATH')}", 'SRCROOT' => path('ios/EpubToMp3'),
      'TARGET_BUILD_DIR' => path('build'), 'FRAMEWORKS_FOLDER_PATH' => 'Frameworks',
      'EXPANDED_CODE_SIGN_IDENTITY' => '-', 'FFI_TEST_TRACE' => path('build/trace'),
      'FFI_TEST_ARTIFACT' => path(relative), 'FFI_TEST_TARGET' => target
    }
    FileUtils.mkdir_p(path('build/Frameworks'))
  end

  def run_script(name, extra)
    Open3.capture3(@environment.merge(extra), '/bin/bash', path("scripts/#{name}"))
  end

  def assert_rebuilt_and_refused(script, extra, task)
    _, error, status = run_script(script, extra.merge('FFI_TEST_BUILD_FAILS_TO_STAMP' => '1'))
    refute status.success?, 'a dylib built from older sources must be refused'
    assert_includes error, 'older Rust sources'
    out, error, status = run_script(script, extra)
    assert status.success?, "#{out}\n#{error}"
    assert_equal [task, task], File.readlines(path('build/trace'), chomp: true)
    assert_equal 'new', File.read(path('build/Frameworks/libconverter_ffi.dylib'))
  end

  def test_ios_bundle_refuses_a_dylib_from_older_sources
    stale_dylib('target/aarch64-apple-ios/release/libconverter_ffi.dylib', 'ios-device')
    assert_rebuilt_and_refused('bundle_converter_ffi_ios.sh', { 'PLATFORM_NAME' => 'iphoneos' },
                               'converter-ffi:ios-device')
  end

  def test_macos_bundle_refuses_a_dylib_from_older_sources
    stale_dylib('target/release/libconverter_ffi.dylib', 'macos-x86_64')
    assert_rebuilt_and_refused('check_converter_ffi_macos.sh',
                               { 'PLATFORM_NAME' => 'macosx', 'FFI_HOST_ARCH' => 'x86_64' }, 'converter-ffi:build')
  end

  # CodeQL's tracer runs the phase translated on an Apple silicon runner: uname says
  # x86_64 there, but the library is an arm64 one, which no prebuilt stamp describes.
  def test_macos_check_is_skipped_on_translated_apple_silicon
    stale_dylib('target/release/libconverter_ffi.dylib', 'macos-x86_64')
    executable('bin/uname', "#!/bin/sh\necho x86_64\n")
    executable('bin/sysctl', "#!/bin/sh\necho 1\n")
    out, error, status = run_script('check_converter_ffi_macos.sh',
                                    { 'PLATFORM_NAME' => 'macosx', 'FFI_TEST_BUILD_FAILS_TO_STAMP' => '1' })
    assert status.success?, "#{out}\n#{error}"
    refute File.exist?(path('build/trace')), 'nothing to rebuild on Apple silicon'
  end

  def test_macos_check_still_runs_on_an_intel_mac
    stale_dylib('target/release/libconverter_ffi.dylib', 'macos-x86_64')
    executable('bin/uname', "#!/bin/sh\necho x86_64\n")
    executable('bin/sysctl', "#!/bin/sh\nexit 1\n")
    assert_rebuilt_and_refused('check_converter_ffi_macos.sh', { 'PLATFORM_NAME' => 'macosx' }, 'converter-ffi:build')
  end

  # The phase runs under /bin/sh without `set -e`: a failed check followed by more commands
  # used to leave the build green with the old dylib.
  def test_xcode_phase_fails_when_the_macos_check_fails
    stale_dylib('target/release/libconverter_ffi.dylib', 'macos-x86_64')
    File.write(path('build/Frameworks/libconverter_ffi.dylib'), 'old')
    project = YAML.safe_load_file(File.join(ROOT, 'ios/EpubToMp3/project.yml'), aliases: true)
    phase = project.dig('targets', 'EpubToMp3', 'postBuildScripts')
                   .find { |script| script['name'] == 'Verify macOS Rust packaging' }
    environment = @environment.merge('PLATFORM_NAME' => 'macosx', 'FFI_HOST_ARCH' => 'x86_64',
                                     'FFI_TEST_BUILD_FAILS_TO_STAMP' => '1')
    _, error, status = Open3.capture3(environment, '/bin/sh', '-c', phase.fetch('script'))
    refute status.success?, "the phase must stop the build: #{error}"
  end

  def test_macos_rebuild_uses_the_macos_sdk_and_system_compiler
    stale_dylib('target/release/libconverter_ffi.dylib', 'macos-x86_64')
    executable('bin/xcrun', "#!/bin/sh\necho /sdk/MacOSX.sdk\n")
    out, error, status = run_script('check_converter_ffi_macos.sh',
                                    { 'PLATFORM_NAME' => 'macosx', 'FFI_HOST_ARCH' => 'x86_64',
                                      'SDKROOT' => '/sdk/iPhoneOS.sdk', 'XCRUN' => path('bin/xcrun'),
                                      'FFI_TEST_ENV' => path('build/env') })
    assert status.success?, "#{out}\n#{error}"
    assert_equal ['/sdk/MacOSX.sdk', '/usr/bin'], File.readlines(path('build/env'), chomp: true)
  end
end
