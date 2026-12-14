require 'minitest/autorun'
require 'tmpdir'
require 'fileutils'
require 'open3'

class IosBundleSigningTest < Minitest::Test
  SCRIPT = File.expand_path('bundle_converter_ffi_ios.sh', __dir__)

  def setup
    @root = Dir.mktmpdir('ios signing fixture with spaces ')
    @scripts = File.join(@root, 'scripts')
    @srcroot = File.join(@root, 'ios', 'EpubToMp3')
    @bin = File.join(@root, 'fake signing tools')
    @products = File.join(@root, 'products')
    @temp = File.join(@root, 'build temp')
    FileUtils.mkdir_p([@scripts, @srcroot, @bin, @products])
    @script = File.join(@scripts, File.basename(SCRIPT))
    FileUtils.cp(SCRIPT, @script)
    # Native architecture/platform verification remains covered by the real
    # CodeQL build; isolate only the copied artifact's signing policy here.
    File.write(File.join(@scripts, 'verify_converter_ffi_ios.sh'), "#!/bin/sh\nexit 0\n")
    @artifact = File.join(@root, 'target/aarch64-apple-ios/release/libconverter_ffi.dylib')
    FileUtils.mkdir_p(File.dirname(@artifact))
    File.binwrite(@artifact, "owned dylib fixture\0")
    @destination = File.join(@products, 'Frameworks with spaces/libconverter_ffi.dylib')
    @trace = File.join(@root, 'signing trace')
    signing = File.join(@bin, 'codesign')
    # Like the real tool, signing rewrites the file: the embedded copy never
    # stays byte-identical to the unsigned artifact once it is signed.
    File.write(signing, <<~SH)
      #!/bin/sh
      set -eu
      printf 'global:%s\\n' "${EXPANDED_CODE_SIGN_IDENTITY:-}" >> "$FIXTURE_TRACE"
      for argument in "$@"; do printf '[%s]' "$argument" >> "$FIXTURE_TRACE"; done
      printf '\\n' >> "$FIXTURE_TRACE"
      if [ "$1" = --force ]; then
        eval "file=\\${$#}"
        printf 'signature:%s\\n' "$3" >> "$file"
      fi
    SH
    File.chmod(0o755, signing)
    # The stale-source check has its own test; here the artifact is current.
    File.write(File.join(@bin, 'mise'), "#!/bin/sh\nexit 0\n")
    File.chmod(0o755, File.join(@bin, 'mise'))
  end

  def teardown
    FileUtils.remove_entry(@root)
  end

  def bundle(allowed, identity = '')
    Open3.capture3({
      'PATH' => "#{@bin}:/usr/bin:/bin", 'SRCROOT' => @srcroot,
      'PLATFORM_NAME' => 'iphoneos', 'TARGET_BUILD_DIR' => @products,
      'FRAMEWORKS_FOLDER_PATH' => 'Frameworks with spaces', 'TARGET_TEMP_DIR' => @temp,
      'CONVERTER_FFI_BUILD_ALWAYS' => '0', 'FIXTURE_TRACE' => @trace,
      'CODE_SIGNING_ALLOWED' => allowed, 'EXPANDED_CODE_SIGN_IDENTITY' => identity
    }, '/bin/bash', @script)
  end

  def signings
    return [] unless File.exist?(@trace)

    File.read(@trace).lines.grep(/\A\[--force\]\[--sign\]/)
  end

  def test_unsigned_host_build_signs_only_the_copied_dylib_ad_hoc
    stdout, stderr, status = bundle('NO')
    assert status.success?, "#{stdout}\n#{stderr}"
    assert_equal "owned dylib fixture\0signature:-\n", File.binread(@destination)
    trace = File.read(@trace)
    assert_includes trace, "[--force][--sign][-][#{@destination}]"
    assert_includes trace, "[--verify][--strict][#{@destination}]"
    assert_equal 2, trace.lines.count { |line| line == "global:\n" }, 'Local ad hoc signing must not change the host signing setting'
    assert_equal [@destination], Dir.glob(File.join(@products, '**', '*')).select { |path| File.file?(path) }
  end

  def test_enabled_signing_without_a_real_identity_still_fails
    _, stderr, status = bundle('YES')
    refute status.success?
    assert_includes stderr, 'missing iOS dylib signing identity'
    refute File.exist?(@trace)
  end

  def test_explicit_signing_identity_is_preserved_for_both_build_modes
    %w[YES NO].each do |allowed|
      # Each mode is its own clean build.
      FileUtils.rm_rf([@trace, @products, @temp])
      _, stderr, status = bundle(allowed, 'Explicit Identity With Spaces')
      assert status.success?, stderr
      trace = File.read(@trace)
      assert_includes trace, '[--force][--sign][Explicit Identity With Spaces]'
      assert_includes trace, 'global:Explicit Identity With Spaces'
    end
  end

  def test_incremental_build_leaves_the_signed_embedded_dylib_untouched
    _, stderr, status = bundle('YES', 'Explicit Identity')
    assert status.success?, stderr
    signed = File.binread(@destination)
    FileUtils.rm_f(@trace)

    stdout, stderr, status = bundle('YES', 'Explicit Identity')
    assert status.success?, stderr
    assert_empty signings, 'An unchanged artifact must not be copied and re-signed: the app seal covers it'
    assert_equal signed, File.binread(@destination)
    assert_includes stdout, 'left untouched'
  end

  def test_changed_artifact_is_replaced_and_signed_again
    _, stderr, status = bundle('YES', 'Explicit Identity')
    assert status.success?, stderr
    File.binwrite(@artifact, "rebuilt dylib fixture\0")
    FileUtils.rm_f(@trace)

    _, stderr, status = bundle('YES', 'Explicit Identity')
    assert status.success?, stderr
    assert_equal 1, signings.size
    assert_equal "rebuilt dylib fixture\0signature:Explicit Identity\n", File.binread(@destination)
  end

  def test_changed_identity_signs_the_embedded_dylib_again
    _, stderr, status = bundle('NO')
    assert status.success?, stderr
    FileUtils.rm_f(@trace)

    _, stderr, status = bundle('YES', 'Explicit Identity')
    assert status.success?, stderr
    assert_equal ["[--force][--sign][Explicit Identity][#{@destination}]\n"], signings
    assert_equal "owned dylib fixture\0signature:Explicit Identity\n", File.binread(@destination)
  end

  def test_missing_embedded_dylib_is_restored_even_when_the_stamp_matches
    _, stderr, status = bundle('YES', 'Explicit Identity')
    assert status.success?, stderr
    FileUtils.rm_f([@trace, @destination])

    _, stderr, status = bundle('YES', 'Explicit Identity')
    assert status.success?, stderr
    assert_equal 1, signings.size
    assert File.exist?(@destination)
  end
end
