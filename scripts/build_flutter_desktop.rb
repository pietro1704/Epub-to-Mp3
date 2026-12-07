#!/usr/bin/env ruby
require "etc"
require "rbconfig"
require "tmpdir"
unless Gem.win_platform?
  require_relative 'native_job'
  NativeJob.build_entrypoint(__FILE__, ARGV, build_dir: File.expand_path('../flutter_app/build', __dir__))
end

platform = ARGV.fetch(0)
abort "Expected a Linux or Windows desktop target" unless %w[linux windows].include?(platform)
root = File.expand_path("..", __dir__)
if Gem.win_platform?
  # Preserve the existing temporary-directory lease without POSIX supervision.
  lease = File.open(File.join(Dir.tmpdir, "epub2mp3.heavy-job.lock"), "a+")
  abort "Another heavy job is active" unless lease.flock(File::LOCK_EX | File::LOCK_NB)
end
Dir.chdir(File.join(root, "flutter_app")) do
  # Linux takes the host default from NativeJob (three on a local Linux host,
  # one on hosted runners). Windows has no supervisor, so a GitHub-hosted runner
  # (a disposable VM) may use up to four jobs. CMake passes
  # CONVERTER_RUNTIME_BUILD_JOBS to the embedded Rust runtime build.
  hosted = ENV["GITHUB_ACTIONS"] == "true" && ENV["RUNNER_ENVIRONMENT"] == "github-hosted" && !ENV["ImageOS"].to_s.empty?
  jobs = (Gem.win_platform? ? (hosted ? Etc.nprocessors.clamp(1, 4) : 1) : NativeJob.local_build_jobs).to_s
  runtime_jobs = Gem.win_platform? ? "1" : jobs
  # A verified CI-built Linux library with this source's content key replaces the Cargo compile
  # (exit 0); any miss or failure builds locally as before. EPUB2MP3_FFI_PREBUILT=0 opts out.
  prebuilt = platform == "linux" && RbConfig::CONFIG["host_cpu"].sub("amd64", "x86_64") == "x86_64" &&
    system("mise", "exec", "--", "ruby", File.join(root, "scripts", "ffi_prebuilt.rb"), "ensure", "linux-x86_64")
  success = system({ "CONVERTER_RUNTIME_PREBUILT" => prebuilt ? "1" : "0", "CMAKE_BUILD_PARALLEL_LEVEL" => jobs, "CARGO_BUILD_JOBS" => jobs, "CONVERTER_RUNTIME_BUILD_JOBS" => runtime_jobs },
    "mise", "exec", "--", "flutter", "build", platform, "--release",
    **(Gem.win_platform? ? {} : NativeJob.child_options))
  exit(success ? 0 : ($?.exitstatus || 1))
end
