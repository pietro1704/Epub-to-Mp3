# frozen_string_literal: true

require 'fileutils'
require 'minitest/autorun'
require 'tmpdir'
require_relative 'rust_cache_env'

class RustCacheEnvTest < Minitest::Test
  def with_path_entry(name)
    Dir.mktmpdir('sccache-path-') do |directory|
      if name
        path = File.join(directory, name)
        File.write(path, "#!/bin/sh\n")
        File.chmod(0o755, path)
      end
      yield directory
    end
  end

  def test_wrapper_is_empty_when_sccache_is_not_on_path
    with_path_entry(nil) { |dir| assert_equal '', RustCacheEnv.wrapper('PATH' => dir) }
  end

  def test_wrapper_is_the_absolute_sccache_on_path
    with_path_entry('sccache') { |dir| assert_equal File.join(dir, 'sccache'), RustCacheEnv.wrapper('PATH' => dir) }
  end

  def test_non_executable_sccache_is_ignored
    with_path_entry('sccache') do |dir|
      File.chmod(0o644, File.join(dir, 'sccache'))
      assert_equal '', RustCacheEnv.wrapper('PATH' => dir)
    end
  end

  def test_opt_out_and_caller_wrapper
    with_path_entry('sccache') do |dir|
      assert_equal '', RustCacheEnv.wrapper('PATH' => dir, 'EPUB2MP3_SCCACHE' => '0')
      assert_equal '/opt/other-wrapper', RustCacheEnv.wrapper('PATH' => dir, 'RUSTC_WRAPPER' => '/opt/other-wrapper')
    end
  end

  def test_cache_cap_is_10g_on_mac_and_20g_elsewhere_unless_configured
    assert_equal '10G', RustCacheEnv.size(host_os: 'darwin24', env: {})
    assert_equal '20G', RustCacheEnv.size(host_os: 'linux-gnu', env: {})
    assert_equal '5G', RustCacheEnv.size(host_os: 'linux-gnu', env: { 'SCCACHE_CACHE_SIZE' => '5G' })
    assert_equal '20G', RustCacheEnv.size(host_os: 'linux-gnu', env: { 'SCCACHE_CACHE_SIZE' => 'lots' })
  end

  def test_mise_toml_hooks_use_this_script_and_never_hardcode_a_wrapper
    text = File.read(File.expand_path('../mise.toml', __dir__))
    assert_includes text, "RUSTC_WRAPPER = \"{{ exec(command='ruby scripts/rust_cache_env.rb wrapper') }}\""
    assert_includes text, "SCCACHE_CACHE_SIZE = \"{{ exec(command='ruby scripts/rust_cache_env.rb size') }}\""
    refute_match(/^\s*sccache\s*=/, text, 'sccache is installed per host, never required by the project tool list')
  end
end
