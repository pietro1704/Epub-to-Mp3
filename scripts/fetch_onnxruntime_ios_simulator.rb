#!/usr/bin/env ruby
# Install the checksum-pinned iOS Simulator (x86_64) ONNX Runtime without compiling it.
#
# github.com/microsoft/onnxruntime was removed upstream in 2026-11, so the source build
# is gone. The runtime is the v1.24.2 shared xcframework that csukuangfj/onnxruntime-libs
# (the sherpa-onnx author, also the macOS source in fetch_onnxruntime_macos.rb) publishes.
# Its simulator slice has minos 15.1, which the iOS 15.2 Simulator used for iPhone SE 1st
# generation loads. The printed directory holds libonnxruntime.1.24.2.dylib for
# ORT_LIB_LOCATION and for scripts/bundle_onnxruntime_apple.sh.
require 'digest'
require 'fileutils'
require 'json'
require 'open3'
require 'rubygems/version'
require 'tmpdir'
require_relative 'native_job'
require_relative 'fetch_onnxruntime_macos'

module PrebuiltIosSimulatorOnnxRuntime
  VERSION = '1.24.2'.freeze
  ARCHIVE_NAME = "onnxruntime-ios-shared-xcframework-#{VERSION}.zip".freeze
  ARCHIVE_SIZE = 22_654_785
  ARCHIVE_SHA256 = 'c13b057969fc4985853c5b423792cf21b941cf77717a913342529c05d1b2a453'.freeze
  # The universal (x86_64 + arm64) simulator framework binary inside the archive.
  BINARY_SHA256 = '55b8289052013218f907a7e4029536d88b317cd9a1fdf6fded207dd6d06f80cc'.freeze
  MAX_MINOS = '15.2'.freeze
  PREFIX = "onnxruntime-ios-shared-xcframework-#{VERSION}/onnxruntime.xcframework/ios-arm64_x86_64-simulator/onnxruntime.framework".freeze
  LIBRARY = "libonnxruntime.#{VERSION}.dylib".freeze
  INSTALL_NAME = "@rpath/#{LIBRARY}".freeze
  # Copied unchanged from the matching macOS archive of the same release; the simulator
  # archive ships no notices and github.com/microsoft/onnxruntime no longer exists.
  NOTICE_DIRECTORY = File.expand_path("../native/licenses/onnxruntime-#{VERSION}", __dir__).freeze
  NOTICES = {
    'LICENSE' => '2f07c72751aed99790b8a4869cf2311df85a860b22ded05fa22803587a48922c',
    'ThirdPartyNotices.txt' => '0e07b95f3a8d6230037707c5c4a2b554d12c4cb67369669ac255635528ffcee2'
  }.freeze
  ROOT = File.expand_path('..', __dir__).freeze

  def self.source_url
    "https://github.com/csukuangfj/onnxruntime-libs/releases/download/v#{VERSION}/#{ARCHIVE_NAME}"
  end

  def self.destination(root = ROOT)
    File.join(root, 'target', 'onnxruntime-ios-simulator-prebuilt', 'x86_64')
  end

  def self.sha256(path)
    Digest::SHA256.file(path).hexdigest
  end

  def self.verified_archive?(path)
    File.file?(path) && File.size(path) == ARCHIVE_SIZE && sha256(path) == ARCHIVE_SHA256
  end

  def self.run(*arguments)
    output, status = Open3.capture2e(*arguments)
    raise "#{arguments.join(' ')} failed: #{output}" unless status.success?
    output
  end

  def self.curl(partial)
    system('curl', '--fail', '--location', '--silent', '--show-error', '--connect-timeout', '15', '--max-time', '300',
           '--max-filesize', ARCHIVE_SIZE.to_s, '--continue-at', '-', '--output', partial, source_url, out: $stderr, err: $stderr)
    $?&.exitstatus
  end

  def self.inspect_library(library)
    raise 'The simulator runtime is missing or is a symlink' unless File.file?(library) && !File.symlink?(library)
    arch = run('xcrun', 'lipo', '-archs', library).strip
    raise "Wrong simulator runtime architecture: #{arch}" unless arch == 'x86_64'
    commands = run('xcrun', 'vtool', '-show-build', library)
    raise 'The runtime is not built for the iOS Simulator' unless commands.match?(/platform\s+IOSSIMULATOR\b/)
    minimum = commands[/\bminos\s+(\S+)/, 1]
    raise "Runtime exceeds the iOS #{MAX_MINOS} Simulator: #{minimum.inspect}" unless minimum && Gem::Version.new(minimum) <= Gem::Version.new(MAX_MINOS)
    dependencies = run('xcrun', 'otool', '-L', library).lines.drop(1).map { |line| line.strip.split.first }
    raise 'Unexpected simulator runtime install name' unless dependencies.shift == INSTALL_NAME
    raise 'Simulator runtime has an unbundled dependency' unless dependencies.all? { |path| path.start_with?('/System/Library/', '/usr/lib/') }
    exports = run('xcrun', 'nm', '-gU', library)
    raise 'Simulator runtime is missing its C API or CPU provider' unless exports.match?(/\b_OrtGetApiBase\s*$/) && exports.match?(/\b_OrtSessionOptionsAppendExecutionProvider_CPU\s*$/)
    minimum
  end

  def self.validate(directory)
    manifest = JSON.parse(File.read(File.join(directory, 'runtime.json')))
    raise 'Unrecognized simulator runtime manifest' unless manifest['schema_version'] == 1 && manifest['version'] == VERSION && manifest['archive_sha256'] == ARCHIVE_SHA256 && manifest['source_url'] == source_url
    library = File.join(directory, manifest.fetch('library'))
    minimum = inspect_library(library)
    raise 'Simulator runtime metadata mismatch' unless manifest['minimum_ios'] == minimum && manifest['sha256'] == sha256(library)
    files = manifest.fetch('files')
    raise 'Simulator runtime notices are missing' unless NOTICES.all? { |name, digest| files[name] == digest }
    files.each do |relative, digest|
      raise 'Invalid runtime manifest file path' if relative.start_with?('/') || relative.split('/').include?('..')
      file = File.join(directory, relative)
      raise "Runtime package checksum mismatch: #{relative}" unless File.file?(file) && !File.symlink?(file) && sha256(file) == digest
    end
    directory
  end

  # Returns the verified archive path, downloading it first when no supplied copy exists.
  def self.obtain_archive(parent, supplied, runner)
    archive = File.join(parent, ARCHIVE_NAME)
    return archive if verified_archive?(archive)
    if supplied && File.file?(supplied)
      raise 'Supplied simulator runtime archive failed checksum verification' unless verified_archive?(supplied)
      FileUtils.cp(supplied, archive)
      return archive
    end
    partial = "#{archive}.part"
    raise "Runtime download failed; partial download preserved: #{partial}" unless PrebuiltOnnxRuntime.download(partial, runner: runner, verifier: method(:verified_archive?))
    raise "Runtime archive failed checksum verification; preserved for inspection: #{partial}" unless verified_archive?(partial)
    File.rename(partial, archive)
    archive
  end

  def self.install(root: ROOT, supplied: ENV['ONNXRUNTIME_IOS_SIMULATOR_ARCHIVE'], runner: method(:curl))
    target = destination(root)
    begin
      return validate(target)
    rescue StandardError => error
      warn "Preparing verified simulator runtime: #{error.message}"
    end
    # Inside a guarded build task the caller already holds the lease; its descriptor is
    # not passed to this child (the Xcode driver spawns it plainly), so do not reopen it.
    lease, inherited = ENV[NativeJob::FD_ENV] ? [nil, true] : NativeJob.lease(NativeJob::LOCK_PATH)
    parent = File.dirname(target)
    FileUtils.mkdir_p(parent)
    archive = obtain_archive(parent, supplied, runner)
    stage = Dir.mktmpdir('.onnxruntime-install-', parent)
    begin
      entries = run('unzip', '-Z1', archive).lines.map(&:strip)
      raise 'Unsafe simulator runtime archive layout' unless entries.all? { |entry| entry.start_with?('onnxruntime-ios-shared-xcframework-') && !entry.split('/').include?('..') }
      run('unzip', '-q', archive, "#{PREFIX}/onnxruntime", "#{PREFIX}/Headers/*", '-d', stage)
      framework = File.join(stage, PREFIX)
      universal = File.join(framework, 'onnxruntime')
      raise 'Simulator framework binary failed checksum verification' unless sha256(universal) == BINARY_SHA256
      package = File.join(stage, 'package')
      FileUtils.mkdir_p(package)
      library = File.join(package, LIBRARY)
      run('xcrun', 'lipo', universal, '-thin', 'x86_64', '-output', library)
      run('xcrun', 'install_name_tool', '-id', INSTALL_NAME, library)
      run('xcrun', 'codesign', '--force', '--sign', '-', library)
      FileUtils.cp_r(File.join(framework, 'Headers'), File.join(package, 'include'))
      NOTICES.each_key { |name| FileUtils.cp(File.join(NOTICE_DIRECTORY, name), File.join(package, name)) }
      File.symlink(LIBRARY, File.join(package, 'libonnxruntime.dylib'))
      minimum = inspect_library(library)
      files = (Dir.glob(File.join(package, 'include', '*')) + NOTICES.keys.map { |name| File.join(package, name) }).to_h { |path| [path.delete_prefix("#{package}/"), sha256(path)] }
      manifest = { 'schema_version' => 1, 'version' => VERSION, 'architecture' => 'x86_64', 'minimum_ios' => minimum, 'execution_provider' => 'CPU', 'source_url' => source_url, 'archive_sha256' => ARCHIVE_SHA256, 'binary_sha256' => BINARY_SHA256, 'sha256' => sha256(library), 'library' => LIBRARY, 'files' => files }
      File.write(File.join(package, 'runtime.json'), JSON.pretty_generate(manifest))
      validate(package)
      File.rename(target, "#{target}.previous-#{Process.pid}-#{Time.now.to_i}") if File.exist?(target)
      File.rename(package, target)
      validate(target)
    ensure
      FileUtils.remove_entry(stage) if File.exist?(stage)
    end
  ensure
    lease&.close unless inherited
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    puts PrebuiltIosSimulatorOnnxRuntime.install
  rescue StandardError => error
    abort error.message
  end
end
