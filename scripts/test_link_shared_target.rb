# frozen_string_literal: true

require 'fileutils'
require 'minitest/autorun'
require 'open3'
require 'tmpdir'
require_relative 'link_shared_target'

class LinkSharedTargetTest < Minitest::Test
  def setup
    @dir = File.realpath(Dir.mktmpdir('shared-target-'))
    @primary = File.join(@dir, 'primary')
    FileUtils.mkdir_p(@primary)
    sh('git', 'init', '-q', '-b', 'master', @primary)
    sh('git', '-C', @primary, '-c', 'user.name=t', '-c', 'user.email=t@example.com', 'commit', '-q', '--allow-empty', '-m', 'init')
    @worktree = File.join(@dir, 'wt')
    sh('git', '-C', @primary, 'worktree', 'add', '-q', '-b', 'topic', @worktree)
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def sh(*command)
    output, status = Open3.capture2e(*command)
    assert status.success?, output
  end

  def test_a_new_worktree_links_to_the_primary_checkout_target
    status, = LinkSharedTarget.link(@worktree, env: {})
    assert_equal :linked, status
    assert_equal File.join(@primary, 'target'), File.readlink(File.join(@worktree, 'target'))
    assert File.directory?(File.join(@primary, 'target'))
  end

  def test_linking_twice_is_idempotent
    LinkSharedTarget.link(@worktree, env: {})
    assert_equal :already, LinkSharedTarget.link(@worktree, env: {}).first
  end

  def test_the_primary_checkout_keeps_its_own_directory
    assert_equal :primary, LinkSharedTarget.link(@primary, env: {}).first
    refute File.symlink?(File.join(@primary, 'target'))
  end

  def test_an_empty_directory_is_replaced_but_content_is_never_touched
    FileUtils.mkdir_p(File.join(@worktree, 'target'))
    assert_equal :linked, LinkSharedTarget.link(@worktree, env: {}).first
    File.delete(File.join(@worktree, 'target'))
    FileUtils.mkdir_p(File.join(@worktree, 'target', 'release'))
    File.write(File.join(@worktree, 'target', 'release', 'keep'), 'x')
    assert_equal :kept, LinkSharedTarget.link(@worktree, env: {}).first
    assert File.file?(File.join(@worktree, 'target', 'release', 'keep'))
    refute File.symlink?(File.join(@worktree, 'target'))
  end

  def test_a_link_to_another_directory_is_refused
    File.symlink(File.join(@dir, 'elsewhere'), File.join(@worktree, 'target'))
    assert_raises(LinkSharedTarget::Failure) { LinkSharedTarget.link(@worktree, env: {}) }
  end

  def test_override_must_be_absolute_and_applies_to_the_primary_too
    assert_raises(LinkSharedTarget::Failure) { LinkSharedTarget.link(@worktree, env: { 'EPUB2MP3_SHARED_TARGET' => 'relative' }) }
    shared = File.join(@dir, 'host-target')
    assert_equal :linked, LinkSharedTarget.link(@primary, env: { 'EPUB2MP3_SHARED_TARGET' => shared }).first
    assert_equal shared, File.readlink(File.join(@primary, 'target'))
  end

  def test_gitignore_covers_the_symlink_form_of_target
    ignore = File.read(File.expand_path('../.gitignore', __dir__)).lines.map(&:strip)
    assert_includes ignore, '/target'
  end
end
