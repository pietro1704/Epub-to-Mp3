# frozen_string_literal: true
require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "digest"
require_relative "fetch_onnxruntime_ios_simulator"

# Contracts for the iOS Simulator ONNX Runtime: a sha-pinned prebuilt download, never a
# source clone (github.com/microsoft/onnxruntime was removed upstream in 2026-11).
class OnnxruntimeSimulatorJobsTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def tracked_texts
    Dir.glob(File.join(ROOT, "{scripts,.github/workflows}", "**", "*")).select { |p| File.file?(p) }
       .reject { |p| p == File.expand_path(__FILE__) } + [File.join(ROOT, "mise.toml")]
  end

  def test_no_script_clones_microsoft_onnxruntime
    offenders = tracked_texts.select do |path|
      text = File.read(path, encoding: "UTF-8", invalid: :replace)
      text.match?(/git['",\s]+clone[^\n]*onnxruntime/) || text.include?("microsoft/onnxruntime.git")
    end
    assert_empty offenders.map { |p| p.delete_prefix("#{ROOT}/") }
  end

  def test_simulator_runtime_download_is_sha_pinned
    mod = PrebuiltIosSimulatorOnnxRuntime
    assert_match(/\A[0-9a-f]{64}\z/, mod::ARCHIVE_SHA256)
    assert_match(/\A[0-9a-f]{64}\z/, mod::BINARY_SHA256)
    assert_operator mod::ARCHIVE_SIZE, :>, 0
    assert_match(%r{\Ahttps://github\.com/csukuangfj/onnxruntime-libs/releases/download/v1\.24\.2/}, mod.source_url)
    refute_includes mod.source_url, "microsoft"
  end

  def test_licence_and_notices_are_pinned_and_packaged
    mod = PrebuiltIosSimulatorOnnxRuntime
    mod::NOTICES.each do |name, digest|
      path = File.join(mod::NOTICE_DIRECTORY, name)
      assert File.file?(path), name
      assert_equal digest, Digest::SHA256.file(path).hexdigest
    end
    assert_equal %w[LICENSE ThirdPartyNotices.txt], mod::NOTICES.keys
    assert_includes File.read(File.join(mod::NOTICE_DIRECTORY, "LICENSE")), "MIT License"
  end

  def test_checksum_mismatch_aborts_without_installing
    Dir.mktmpdir do |root|
      supplied = File.join(root, "supplied.zip")
      File.write(supplied, "not the pinned archive")
      error = assert_raises(RuntimeError) { PrebuiltIosSimulatorOnnxRuntime.install(root: root, supplied: supplied) }
      assert_match(/checksum/i, error.message)
      refute File.exist?(PrebuiltIosSimulatorOnnxRuntime.destination(root))
    end
  end

  # The Xcode driver spawns the fetcher inside the build lease without passing its descriptor.
  def test_runs_without_reopening_a_lease_held_by_the_caller
    Dir.mktmpdir do |root|
      supplied = File.join(root, "supplied.zip")
      File.write(supplied, "not the pinned archive")
      env = { NativeJob::FD_ENV => "99", NativeJob::PATH_ENV => NativeJob::LOCK_PATH }
      saved = env.keys.to_h { |key| [key, ENV[key]] }
      env.each { |key, value| ENV[key] = value }
      error = assert_raises(RuntimeError) { PrebuiltIosSimulatorOnnxRuntime.install(root: root, supplied: supplied) }
      assert_match(/checksum/i, error.message)
    ensure
      saved.each { |key, value| ENV[key] = value }
    end
  end

  def test_downloaded_archive_with_wrong_checksum_is_preserved_and_rejected
    Dir.mktmpdir do |root|
      runner = lambda do |partial|
        File.write(partial, "tampered")
        0
      end
      error = assert_raises(RuntimeError) { PrebuiltIosSimulatorOnnxRuntime.install(root: root, runner: runner, supplied: nil) }
      assert_match(/checksum/i, error.message)
      refute File.exist?(PrebuiltIosSimulatorOnnxRuntime.destination(root))
    end
  end

  def test_consumers_use_the_fetcher_not_a_source_build
    refute File.exist?(File.join(ROOT, "scripts/build_onnxruntime_ios_simulator.sh"))
    assert_includes File.read(File.join(ROOT, "mise.toml")), "fetch_onnxruntime_ios_simulator.rb"
    inputs = File.read(File.join(ROOT, "scripts/ffi_prebuilt.rb"))
    assert_includes inputs, "scripts/fetch_onnxruntime_ios_simulator.rb"
    refute_includes inputs, "build_onnxruntime_ios_simulator.sh"
    refute_includes File.read(File.join(ROOT, "scripts/bundle_onnxruntime_apple.sh")), "onnxruntime-ios15-src"
  end

  def test_macos_source_fallback_never_fetches_upstream_sources
    script = File.read(File.join(ROOT, "scripts/build_onnxruntime_macos.sh"))
    refute_match(/'git',\s*'clone'/, script)
    assert_includes script, "ONNXRUNTIME_SOURCE_DIR"
  end
end
