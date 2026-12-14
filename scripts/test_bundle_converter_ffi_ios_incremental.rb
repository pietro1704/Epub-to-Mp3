# frozen_string_literal: true
require 'minitest/autorun'
require 'tmpdir'
require 'fileutils'
require 'open3'

# An incremental iOS build must not rewrite an embedded converter-ffi dylib that is
# unchanged: the app bundle was sealed over it, and a later rewrite makes the app
# fail verification ("a sealed resource is missing or invalid").
class BundleConverterFfiIosIncrementalTest < Minitest::Test
  ROOT = File.expand_path(ENV.fetch('FFI_BUNDLE_TEST_ROOT', File.expand_path('..', __dir__)))
  SCRIPT = ENV.fetch('FFI_BUNDLER_UNDER_TEST', File.join(ROOT, 'scripts/bundle_converter_ffi_ios.sh'))

  def setup
    @temporary = Dir.mktmpdir('ffi bundle with spaces ')
    scripts = File.join(@temporary, 'scripts')
    bin = File.join(@temporary, 'bin')
    @srcroot = File.join(@temporary, 'ios/EpubToMp3')
    artifact_dir = File.join(@temporary, 'target/aarch64-apple-ios/release')
    FileUtils.mkdir_p([scripts, bin, @srcroot, artifact_dir])
    @artifact = File.join(artifact_dir, 'libconverter_ffi.dylib')
    File.write(@artifact, 'dylib-original')
    @script = File.join(scripts, 'bundle_converter_ffi_ios.sh')
    FileUtils.cp(SCRIPT, @script)
    File.write(File.join(scripts, 'verify_converter_ffi_ios.sh'), "#!/bin/sh\nexit 0\n")
    @trace = File.join(@temporary, 'signs')
    File.write(File.join(bin, 'codesign'), <<~SH)
      #!/bin/sh
      # Like the real tool, signing rewrites the file it signs.
      case "$*" in *--force*)
        printf 'sign\\n' >> "$FFI_TEST_TRACE"
        eval "file=\\${$#}"
        printf 'signature' >> "$file" ;;
      esac
      exit 0
    SH
    File.chmod(0o755, File.join(bin, 'codesign'))
    # The stale-source check has its own test; here the artifact is current.
    File.write(File.join(bin, 'mise'), "#!/bin/sh\nexit 0\n")
    File.chmod(0o755, File.join(bin, 'mise'))
    @build = File.join(@temporary, 'build')
    @embedded = File.join(@build, 'Fixture.app/Frameworks/libconverter_ffi.dylib')
    @environment = {
      'PATH' => "#{bin}:#{ENV.fetch('PATH')}", 'PLATFORM_NAME' => 'iphoneos', 'SRCROOT' => @srcroot,
      'TARGET_BUILD_DIR' => @build, 'TARGET_TEMP_DIR' => File.join(@temporary, 'build temp'),
      'FRAMEWORKS_FOLDER_PATH' => 'Fixture.app/Frameworks',
      'EXPANDED_CODE_SIGN_IDENTITY' => 'Fixture Identity', 'FFI_TEST_TRACE' => @trace
    }
  end

  def teardown
    FileUtils.remove_entry(@temporary) if @temporary && File.directory?(@temporary)
  end

  def bundle
    output, error, status = Open3.capture3(@environment, '/bin/bash', @script)
    assert status.success?, "#{output}\n#{error}"
  end

  def signs
    File.exist?(@trace) ? File.read(@trace).lines.size : 0
  end

  def test_unchanged_dylib_is_neither_rewritten_nor_resigned
    bundle
    assert_equal 1, signs
    File.utime(Time.at(1_600_000_000), Time.at(1_600_000_000), @embedded)
    bundle
    assert_equal 1, signs, 'an unchanged embedded dylib must not be signed again'
    assert_equal Time.at(1_600_000_000), File.mtime(@embedded), 'an unchanged embedded dylib keeps its mtime'
  end

  def test_changed_artifact_replaces_and_signs_the_embedded_dylib
    bundle
    File.write(@artifact, 'dylib-new!!!')
    bundle
    assert_equal 2, signs
    assert_equal 'dylib-new!!!signature', File.read(@embedded)
  end
end
