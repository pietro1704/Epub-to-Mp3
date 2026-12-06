#!/usr/bin/env ruby
# frozen_string_literal: true

# Values for the sccache hooks in mise.toml [env]. sccache is opt-in by presence:
# nothing changes on a host (or CI runner) where it is not on PATH.
#
#   ruby scripts/rust_cache_env.rb wrapper   # absolute sccache path, or empty
#   ruby scripts/rust_cache_env.rb size      # cache cap: 10G on macOS, 20G elsewhere
#
# EPUB2MP3_SCCACHE=0 turns it off for one command. An RUSTC_WRAPPER already set by
# the caller is kept as it is. Plain Ruby that runs on the macOS system Ruby too.
module RustCacheEnv
  MAC_CACHE_SIZE = '10G'
  OTHER_CACHE_SIZE = '20G'

  module_function

  def wrapper(env = ENV)
    existing = env['RUSTC_WRAPPER'].to_s
    return existing unless existing.empty?
    return '' if env['EPUB2MP3_SCCACHE'] == '0'

    env.fetch('PATH', '').split(File::PATH_SEPARATOR).each do |directory|
      next if directory.empty?

      candidate = File.join(directory, 'sccache')
      return candidate if File.file?(candidate) && File.executable?(candidate)
    end
    ''
  end

  def size(host_os: RbConfig::CONFIG['host_os'], env: ENV)
    configured = env['SCCACHE_CACHE_SIZE'].to_s
    return configured if configured.match?(/\A[1-9][0-9]*[KMGT]?\z/)

    host_os.to_s.include?('darwin') ? MAC_CACHE_SIZE : OTHER_CACHE_SIZE
  end

  def main(argv)
    case argv.first
    when 'wrapper' then puts wrapper
    when 'size' then puts size
    else
      warn 'Usage: rust_cache_env.rb wrapper|size'
      return 2
    end
    0
  end
end

require 'rbconfig'
exit RustCacheEnv.main(ARGV) if $PROGRAM_NAME == __FILE__
