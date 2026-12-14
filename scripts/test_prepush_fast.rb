# frozen_string_literal: true

require 'fileutils'
require 'minitest/autorun'
require 'open3'
require 'tmpdir'

# scripts/prepush_fast.sh selects gates from changed paths; --dry-run only prints them.
class PrepushFastTest < Minitest::Test
  SCRIPT = File.expand_path('prepush_fast.sh', __dir__)

  def plan(*paths)
    Dir.mktmpdir do |tmp|
      run = ->(*cmd) { Open3.capture3(*cmd, chdir: tmp) }
      run.call('git', 'init', '-q', '-b', 'master')
      File.write(File.join(tmp, 'seed'), 'x')
      run.call('git', 'add', 'seed')
      run.call('git', '-c', 'user.name=t', '-c', 'user.email=t@t', 'commit', '-q', '-m', 'seed')
      run.call('git', 'update-ref', 'refs/remotes/origin/master', 'HEAD')
      paths.each do |path|
        FileUtils.mkdir_p(File.dirname(File.join(tmp, path)))
        File.write(File.join(tmp, path), "x\n")
      end
      out, err, status = run.call('bash', SCRIPT, '--dry-run')
      assert status.success?, err
      out
    end
  end

  def test_flutter_change_selects_analyze_only
    out = plan('flutter_app/lib/a.dart')
    assert_includes out, 'flutter analyze'
    refute_includes out, 'cargo'
  end

  def test_ci_list_change_selects_coverage_and_order_guard
    out = plan('.github/macos-test-classes.txt')
    assert_includes out, 'XCTest class coverage and duplicate guard'
    assert_includes out, 'CI runtime scope'
  end

  def test_rust_change_selects_fmt_and_the_touched_crate
    out = plan('crates/converter-core/src/x.rs')
    assert_includes out, 'cargo fmt --check'
    assert_includes out, 'cargo check converter-core'
  end

  def test_no_gate_runs_a_shell_function_through_nice
    out = plan('crates/converter-core/src/x.rs')
    refute_match(/nice -n 15 mise_x/, out)
  end

  def test_touched_script_selects_its_own_test
    out = plan('scripts/xctest_class_coverage.rb', 'scripts/test_xctest_class_coverage.rb')
    assert_equal 1, out.scan('script test scripts/test_xctest_class_coverage.rb').size
  end

  def test_unrelated_change_selects_nothing
    assert_includes plan('notes.md'), 'no fast gate applies'
  end
end
