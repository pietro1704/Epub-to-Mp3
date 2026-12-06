# frozen_string_literal: true

require 'fileutils'
require 'minitest/autorun'
require 'open3'
require 'tmpdir'

# The helper is POSIX sh because mise renders [env] before any mise tool (Ruby included) is on PATH.
class RustCacheEnvTest < Minitest::Test
  SCRIPT = File.expand_path('rust_cache_env.sh', __dir__)

  def call(mode, env = {})
    output, status = Open3.capture2e({ 'RUSTC_WRAPPER' => nil, 'EPUB2MP3_SCCACHE' => nil, 'SCCACHE_CACHE_SIZE' => nil,
                                       'MISE_DATA_DIR' => '/nonexistent' }.merge(env), '/bin/sh', SCRIPT, mode, unsetenv_others: false)
    assert status.success?, output
    output.strip
  end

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

  def path_for(dir) = "#{dir}:/usr/bin:/bin"

  def test_wrapper_is_empty_when_sccache_is_not_installed
    with_path_entry(nil) { |dir| assert_equal '', call('wrapper', 'PATH' => path_for(dir)) }
  end

  def test_wrapper_is_the_absolute_sccache_on_path
    with_path_entry('sccache') { |dir| assert_equal File.join(dir, 'sccache'), call('wrapper', 'PATH' => path_for(dir)) }
  end

  def test_the_mise_shim_is_found_when_the_render_path_lacks_it
    Dir.mktmpdir('mise-data-') do |data|
      FileUtils.mkdir_p(File.join(data, 'shims'))
      shim = File.join(data, 'shims', 'sccache')
      File.write(shim, "#!/bin/sh\n")
      File.chmod(0o755, shim)
      assert_equal shim, call('wrapper', 'PATH' => '/usr/bin:/bin', 'MISE_DATA_DIR' => data)
    end
  end

  def test_non_executable_sccache_is_ignored
    with_path_entry('sccache') do |dir|
      File.chmod(0o644, File.join(dir, 'sccache'))
      assert_equal '', call('wrapper', 'PATH' => path_for(dir))
    end
  end

  def test_opt_out_and_caller_wrapper
    with_path_entry('sccache') do |dir|
      assert_equal '', call('wrapper', 'PATH' => path_for(dir), 'EPUB2MP3_SCCACHE' => '0')
      assert_equal '/opt/other-wrapper', call('wrapper', 'PATH' => path_for(dir), 'RUSTC_WRAPPER' => '/opt/other-wrapper')
    end
  end

  def test_cache_cap_is_10g_on_mac_and_20g_elsewhere_unless_configured
    default = RbConfig::CONFIG['host_os'].include?('darwin') ? '10G' : '20G'
    assert_equal default, call('size')
    assert_equal '5G', call('size', 'SCCACHE_CACHE_SIZE' => '5G')
    assert_equal default, call('size', 'SCCACHE_CACHE_SIZE' => 'lots')
  end

  def test_unknown_mode_fails
    _, status = Open3.capture2e('/bin/sh', SCRIPT, 'bogus')
    refute status.success?
  end

  def test_mise_toml_hooks_use_this_script_and_never_hardcode_a_wrapper
    text = File.read(File.expand_path('../mise.toml', __dir__))
    assert_includes text, "RUSTC_WRAPPER = \"{{ exec(command='sh scripts/rust_cache_env.sh wrapper') }}\""
    assert_includes text, "SCCACHE_CACHE_SIZE = \"{{ exec(command='sh scripts/rust_cache_env.sh size') }}\""
    refute_match(/^\s*sccache\s*=/, text, 'sccache is installed per host, never required by the project tool list')
  end
end
