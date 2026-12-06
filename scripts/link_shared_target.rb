#!/usr/bin/env ruby
# frozen_string_literal: true

# One Cargo target directory per host: a linked worktree's `target` becomes a
# symlink to the primary checkout's `target`, so dependency builds, the prebuilt
# FFI libraries and eSpeak data are reused by every worktree.
#
#   ruby scripts/link_shared_target.rb link [--root PATH]
#   ruby scripts/link_shared_target.rb add PATH BRANCH [BASE]   # git worktree add + link
#
# A symlink, not CARGO_TARGET_DIR, because Xcode phases, packagers and the
# artifact cache address `<checkout>/target/...` directly. EPUB2MP3_SHARED_TARGET
# overrides the shared directory (it must be absolute). Compilers still run one
# at a time per host under scripts/native_job.rb's lease, and Cargo locks the
# directory itself. A real `target` directory that already has content is never
# touched; remove it yourself after saving what you need.
require 'fileutils'
require 'open3'

module LinkSharedTarget
  class Failure < StandardError; end

  module_function

  def git(root, *args)
    output, error, status = Open3.capture3('git', '-C', root, *args)
    raise Failure, "git #{args.join(' ')} failed: #{error.strip}" unless status.success?

    output.strip
  end

  def primary_checkout(root)
    common = File.expand_path(git(root, 'rev-parse', '--git-common-dir'), root)
    raise Failure, "Unexpected Git common directory: #{common}" unless File.basename(common) == '.git'

    File.realpath(File.dirname(common))
  end

  def shared_target(root, env: ENV)
    override = env['EPUB2MP3_SHARED_TARGET'].to_s
    unless override.empty?
      raise Failure, 'EPUB2MP3_SHARED_TARGET must be an absolute path' unless override.start_with?('/')

      return override
    end
    File.join(primary_checkout(root), 'target')
  end

  # Returns [status, message]; status is :primary, :linked, :already, :kept.
  def link(root, env: ENV)
    root = File.realpath(root)
    return [:primary, 'primary checkout: its own target directory is the shared one'] if root == primary_checkout(root) && env['EPUB2MP3_SHARED_TARGET'].to_s.empty?

    shared = shared_target(root, env: env)
    local = File.join(root, 'target')
    if File.symlink?(local)
      return [:already, "target already links to #{File.readlink(local)}"] if File.readlink(local) == shared

      raise Failure, "target links to #{File.readlink(local)}, not #{shared}; remove that link first"
    end
    if File.exist?(local)
      raise Failure, "#{local} is not a directory" unless File.directory?(local)
      return [:kept, "#{local} has content; kept as it is (shared: #{shared})"] unless Dir.empty?(local)

      Dir.rmdir(local)
    end
    FileUtils.mkdir_p(shared)
    File.symlink(shared, local)
    [:linked, "target -> #{shared}"]
  end

  def add(root, path, branch, base)
    git(root, 'worktree', 'add', '-b', branch, path, base || 'origin/master')
    link(path)
  end

  def main(argv)
    command = argv.shift
    case command
    when 'link'
      root = argv.first == '--root' ? File.expand_path(argv[1]) : Dir.pwd
      status, message = link(root)
      puts "#{status}: #{message}"
      0
    when 'add'
      path, branch, base = argv
      raise Failure, 'Usage: link_shared_target.rb add PATH BRANCH [BASE]' unless path && branch

      status, message = add(Dir.pwd, File.expand_path(path), branch, base)
      puts "#{status}: #{message}"
      0
    else
      warn 'Usage: link_shared_target.rb link [--root PATH] | add PATH BRANCH [BASE]'
      2
    end
  rescue Failure => error
    warn "error: #{error.message}"
    1
  end
end

exit LinkSharedTarget.main(ARGV) if $PROGRAM_NAME == __FILE__
