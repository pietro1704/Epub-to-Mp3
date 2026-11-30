#!/usr/bin/env ruby
require 'minitest/autorun'
require 'tmpdir'
require_relative 'fetch_onnxruntime_macos'

class FetchOnnxRuntimeMacosDownloadTest < Minitest::Test
  BODY = 'pinned runtime archive'.freeze

  def download(statuses)
    @seen = []
    @delays = []
    Dir.mktmpdir do |directory|
      partial = File.join(directory, 'runtime.zip.part')
      runner = lambda do |path|
        @seen << (File.file?(path) ? File.size(path) : 0)
        status = statuses.shift
        File.write(path, status.zero? ? BODY : BODY.byteslice(0, 6))
        status
      end
      PrebuiltOnnxRuntime.download(partial, runner: runner, sleeper: ->(delay) { @delays << delay },
                                            verifier: ->(path) { File.read(path) == BODY })
    end
  end

  def test_one_transient_failure_is_retried_and_resumes_the_partial_file
    assert_equal true, download([56, 0])
    assert_equal [0, 6], @seen
    assert_equal 1, @delays.size
  end

  def test_retries_are_bounded
    assert_equal false, download([22, 56, 56, 56, 0])
    assert_equal PrebuiltOnnxRuntime::DOWNLOAD_ATTEMPTS, @seen.size
  end

  def test_a_local_failure_is_not_retried
    assert_equal false, download([23, 0])
    assert_equal 1, @seen.size
  end
end
