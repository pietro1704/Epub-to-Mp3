# frozen_string_literal: true

require 'fileutils'
require 'minitest/autorun'
require 'open3'
require 'tmpdir'

# scripts/auto_rebase_list_conflicts.sh against a local bare remote and a stub `gh`.
class AutoRebaseListConflictsTest < Minitest::Test
  SCRIPT = File.expand_path('auto_rebase_list_conflicts.sh', __dir__)
  LIST = '.github/macos-test-classes.txt'

  def git(dir, *args) = Open3.capture3('git', '-C', dir, *args)

  def sh!(dir, *args)
    out, err, status = git(dir, *args)
    raise "git #{args.join(' ')}: #{err}" unless status.success?

    out
  end

  def commit(dir, path, text, message)
    FileUtils.mkdir_p(File.dirname(File.join(dir, path)))
    File.write(File.join(dir, path), text)
    sh!(dir, 'add', path)
    sh!(dir, '-c', 'user.name=t', '-c', 'user.email=t@t', 'commit', '-q', '-m', message)
  end

  # origin/master and a PR branch that both add a different class to the same list gap.
  def scenario(other_file: false)
    Dir.mktmpdir do |tmp|
      remote = File.join(tmp, 'remote.git')
      work = File.join(tmp, 'work')
      Open3.capture3('git', 'init', '-q', '--bare', '-b', 'master', remote)
      Open3.capture3('git', 'clone', '-q', remote, work)
      sh!(work, 'checkout', '-q', '-b', 'master')
      commit(work, LIST, "# header\nAaa\nCcc\nEee\n", 'base')
      commit(work, 'other.txt', "x\n", 'other') if other_file
      sh!(work, 'push', '-q', 'origin', 'master')
      sh!(work, 'checkout', '-q', '-b', 'pr')
      commit(work, LIST, "# header\nAaa\nBbb\nCcc\nEee\n", 'pr adds Bbb')
      commit(work, 'other.txt', "pr\n", 'pr other') if other_file
      sh!(work, 'push', '-q', 'origin', 'pr')
      sh!(work, 'checkout', '-q', 'master')
      commit(work, LIST, "# header\nAaa\nCcc\nDdd\nEee\n", 'master adds Ddd')
      commit(work, 'other.txt', "master\n", 'master other') if other_file
      sh!(work, 'push', '-q', 'origin', 'master')
      bin = File.join(tmp, 'bin')
      FileUtils.mkdir_p(bin)
      File.write(File.join(bin, 'gh'), "#!/bin/sh\nprintf 'pr\\tmaster\\tDIRTY\\tfalse\\n'\n")
      FileUtils.chmod(0o755, File.join(bin, 'gh'))
      yield work, remote, { 'PATH' => "#{bin}:#{ENV.fetch('PATH')}" }
    end
  end

  def run_script(work, env, *args) = Open3.capture3(env, SCRIPT, *args, '1', chdir: work)

  def remote_list(remote) = Open3.capture3('git', '-C', remote, 'show', "pr:#{LIST}")[0]

  def test_sorted_union_is_pushed
    scenario do |work, remote, env|
      _out, err, status = run_script(work, env)
      assert status.success?, err
      assert_equal "# header\nAaa\nBbb\nCcc\nDdd\nEee\n", remote_list(remote)
    end
  end

  def test_dry_run_pushes_nothing
    scenario do |work, remote, env|
      out, err, status = run_script(work, env, '--dry-run')
      assert status.success?, err
      assert_includes out, 'dry run'
      assert_equal "# header\nAaa\nBbb\nCcc\nEee\n", remote_list(remote)
    end
  end

  def test_conflict_in_another_file_aborts_without_pushing
    scenario(other_file: true) do |work, remote, env|
      _out, err, status = run_script(work, env)
      assert_equal 2, status.exitstatus, err
      assert_equal "# header\nAaa\nBbb\nCcc\nEee\n", remote_list(remote)
    end
  end
end
