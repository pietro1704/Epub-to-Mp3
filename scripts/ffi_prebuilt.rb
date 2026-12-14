#!/usr/bin/env ruby
# frozen_string_literal: true

# Content-addressed prebuilt converter-ffi libraries.
#
# CI (.github/workflows/ffi-prebuilt.yml) builds the FFI per target and publishes
# it as assets of the rolling GitHub release `ffi-prebuilt`. The asset name carries
# a content key of every input that changes the compiled bytes: Cargo manifests and
# lockfile, crates/, native/, the Rust version, the build recipe, features and the
# Debug/Release profile. A local build computes the same key, downloads the match
# with `gh`, verifies it (sha256 sidecar, manifest, per-file hashes, Mach-O CPU)
# and installs it where the local build would have written it. Any miss, offline
# run, bad checksum or bug makes `ensure` exit non-zero and the caller compiles
# locally exactly as before. EPUB2MP3_FFI_PREBUILT=0 skips the whole mechanism.
#
#   ffi_prebuilt.rb key TARGET [--profile P]
#   ffi_prebuilt.rb check TARGET [--profile P]       exit 0 the built library matches the sources, 1 stale
#   ffi_prebuilt.rb stamp TARGET [--profile P]       record the sources a local compile was built from
#   ffi_prebuilt.rb ensure TARGET [--profile P]      exit 0 installed/current, 1 build locally, 3 disabled/n.a.
#   ffi_prebuilt.rb package TARGET --profile P --out DIR     (CI producer)
#   ffi_prebuilt.rb package-data --out DIR                   (CI producer)
#   ffi_prebuilt.rb plan [--json]                            targets whose key has no published asset
#   ffi_prebuilt.rb publish DIR                              upload to the rolling release and prune
require 'digest'
require 'fileutils'
require 'json'
require 'open3'
require 'optparse'
require 'rbconfig'
require 'timeout'
require 'tmpdir'

module FfiPrebuilt
  class Failure < StandardError; end

  SCHEMA = 1
  # Bump when the build recipe below or its CI producer changes in a way the inputs do not show.
  RECIPE = 1
  REPOSITORY = 'pietro1704/Epub-to-Mp3'
  RELEASE_TAG = 'ffi-prebuilt'
  OPT_OUT = 'EPUB2MP3_FFI_PREBUILT'
  KEEP_KEYS = 4
  KEY_LENGTH = 32
  MAX_ARCHIVE_BYTES = 400 * 1024 * 1024
  MAX_EXPANDED_BYTES = 900 * 1024 * 1024
  GH_TIMEOUT = 180

  INPUT_PATHS = %w[
    Cargo.toml Cargo.lock .cargo rust-toolchain rust-toolchain.toml crates native
    scripts/apple_target_clang.sh scripts/fetch_onnxruntime_ios_simulator.rb
    scripts/fetch_onnxruntime_macos.rb scripts/prepare_onnxruntime_macos.rb
  ].freeze
  DATA_INPUT_PATHS = %w[Cargo.toml Cargo.lock .cargo native/vendor/espeak-rs-sys native/vendor/espeak-rs].freeze
  EXCLUDED = [%r{\Acrates/[^/]+/tests/}, /\.md\z/].freeze
  ESPEAK_INSTALL = 'target/espeak-data/release/build/espeak-rs-sys-prebuilt/out/build/espeak-ng-data'
  ESPEAK_REQUIRED = %w[phontab phondata].freeze

  MACHO_CPU = { 'x86_64' => 0x01000007, 'arm64' => 0x0100000c }.freeze
  # ELF e_machine of the Linux and Android libraries.
  ELF_MACHINE = { 'x86_64' => 62, 'aarch64' => 183 }.freeze
  # Extra build inputs of a target beyond INPUT_PATHS; they leave the other targets' keys unchanged.
  LINUX_INPUTS = %w[flutter_app/cmake/converter_runtime.cmake flutter_app/cmake/stage_converter_runtime.cmake].freeze
  ANDROID_INPUTS = %w[scripts/build_converter_ffi_android.rb scripts/fetch_onnxruntime_android.rb].freeze

  # `library` is relative to the checkout; %<profile>s is the Cargo profile directory.
  TARGETS = {
    'macos-x86_64' => {
      triple: 'x86_64-apple-darwin', profiles: %w[release], cpu: 'x86_64', runner: 'macos-15-intel',
      library: 'target/release/libconverter_ffi.dylib', host: %w[darwin x86_64],
      recipe: 'macOS deployment target 12.0; Xcode 16.4; ORT dynamic; --features piper-runtime'
    },
    'ios-device' => {
      triple: 'aarch64-apple-ios', profiles: %w[release], cpu: 'arm64', runner: 'macos-15',
      library: 'target/aarch64-apple-ios/release/libconverter_ffi.dylib', host: %w[darwin],
      recipe: 'iOS deployment target 15.0; Xcode 16.4; --features piper-runtime'
    },
    'ios-simulator-x86_64' => {
      triple: 'x86_64-apple-ios', profiles: %w[debug release], cpu: 'x86_64', runner: 'macos-15-intel',
      library: 'target/x86_64-apple-ios/%<profile>s/libconverter_ffi.dylib', host: %w[darwin],
      recipe: 'iOS Simulator deployment target 15.0; Xcode 16.4; dynamic ORT; --features piper-runtime'
    },
    'linux-x86_64' => {
      triple: 'x86_64-unknown-linux-gnu', profiles: %w[release], cpu: 'x86_64', format: :elf, runner: 'ubuntu-24.04',
      library: 'target/flutter-Linux-x86_64/release/libconverter_ffi.so', host: %w[linux x86_64],
      espeak_base: 'target/flutter-Linux-x86_64', inputs: LINUX_INPUTS,
      recipe: 'ubuntu-24.04 glibc; the Flutter Linux CMake recipe (static ORT, rpath $ORIGIN, static eSpeak); --features piper-runtime'
    },
    'android-arm64' => {
      triple: 'aarch64-linux-android', profiles: %w[release], cpu: 'aarch64', format: :elf, runner: 'ubuntu-24.04',
      library: 'target/piper-android/aarch64-linux-android/release/libconverter_ffi.so', host: %w[linux x86_64],
      features: %w[android-jni piper-runtime], inputs: ANDROID_INPUTS, runtime_manifest: true,
      recipe: 'Android NDK 28.2.13676358, API 24; dynamic ORT 1.23.2; --features android-jni,piper-runtime'
    }
  }.freeze

  module_function

  def enabled?(env = ENV)
    !%w[0 false off no].include?(env[OPT_OUT].to_s.downcase)
  end

  def target_config(name)
    TARGETS.fetch(name) { raise Failure, "Unknown target #{name}; choose from #{TARGETS.keys.join(', ')}" }
  end

  def profile_for(name, profile)
    config = target_config(name)
    profile ||= config[:profiles].first
    raise Failure, "#{name} has no #{profile} profile (#{config[:profiles].join(', ')})" unless config[:profiles].include?(profile)

    profile
  end

  def library_path(root, name, profile)
    File.join(root, format(target_config(name)[:library], profile: profile))
  end

  def library_name(name)
    File.basename(target_config(name)[:library])
  end

  # Version pinned in mise.toml [tools]; the toolchain bump that triggers a rebuild.
  def rust_version(root)
    line = File.read(File.join(root, 'mise.toml')).lines.find { |text| text.match?(/\Arust\s*=/) }
    version = line && line[/"([^"]+)"/, 1]
    raise Failure, 'mise.toml does not pin a Rust version' unless version

    version
  end

  def input_files(root, paths)
    output, error, status = Open3.capture3('git', '-C', root, 'ls-files', '-z', '--cached', '--others', '--exclude-standard', '--', *paths)
    raise Failure, "Cannot enumerate build inputs: #{error.strip}" unless status.success?

    files = output.split("\0").uniq.sort.reject { |path| EXCLUDED.any? { |pattern| path.match?(pattern) } }
    files.each_with_object({}) do |relative, digests|
      path = File.join(root, relative)
      digests[relative] = Digest::SHA256.file(path).hexdigest if File.file?(path) && !File.symlink?(path)
    end
  end

  def canonical(value)
    JSON.generate(value.is_a?(Hash) ? value.keys.sort.to_h { |key| [key, value[key]] } : value)
  end

  def feature_list(env = ENV)
    env['CONVERTER_FFI_ENABLE_PIPER'] == '0' ? [] : %w[piper-runtime]
  end

  # Features a published library of `name` is built with; empty when Piper is switched off.
  def features_for(name, env = ENV)
    env['CONVERTER_FFI_ENABLE_PIPER'] == '0' ? [] : target_config(name).fetch(:features, %w[piper-runtime])
  end

  # Full content key of one library: target + profile + features + recipe + sources.
  def key(root, name, profile, features: features_for(name))
    config = target_config(name)
    identity = {
      'schema' => SCHEMA, 'recipe' => RECIPE, 'kind' => 'ffi', 'target' => name, 'triple' => config[:triple],
      'profile' => profile_for(name, profile), 'features' => features, 'build' => config[:recipe],
      'rust' => rust_version(root), 'files' => input_files(root, INPUT_PATHS)
    }
    extra = config[:inputs]
    identity['target_files'] = input_files(root, extra) if extra
    Digest::SHA256.hexdigest(canonical(identity))[0, KEY_LENGTH]
  end

  def data_key(root)
    identity = {
      'schema' => SCHEMA, 'recipe' => RECIPE, 'kind' => 'espeak-data', 'rust' => rust_version(root),
      'files' => input_files(root, DATA_INPUT_PATHS)
    }
    Digest::SHA256.hexdigest(canonical(identity))[0, KEY_LENGTH]
  end

  def asset_name(name, profile, key)
    "ffi-#{name}-#{profile}-#{key}.tar.gz"
  end

  def data_asset_name(key)
    "espeak-data-#{key}.tar.gz"
  end

  # --- GitHub access through `gh` ------------------------------------------------------------
  class Gh
    def initialize(repository: REPOSITORY, tag: RELEASE_TAG)
      @repository = repository
      @tag = tag
    end

    def run(*args)
      output = +''
      status = nil
      Timeout.timeout(GH_TIMEOUT) do
        output, status = Open3.capture2e('gh', *args)
      end
      raise Failure, "gh #{args.first(2).join(' ')} failed: #{output.strip[0, 300]}" unless status.success?

      output
    rescue Errno::ENOENT
      raise Failure, 'gh is not installed'
    rescue Timeout::Error
      raise Failure, "gh timed out after #{GH_TIMEOUT}s"
    end

    # [{ 'name' => ..., 'createdAt' => ... }]; an absent release is an empty list.
    def assets
      output = run('release', 'view', @tag, '--repo', @repository, '--json', 'assets')
      JSON.parse(output).fetch('assets')
    rescue Failure => error
      return [] if error.message.include?('release not found')

      raise
    end

    def download(names, directory)
      run('release', 'download', @tag, '--repo', @repository, '--dir', directory, '--clobber',
          *names.flat_map { |name| ['--pattern', name] })
    end

    def ensure_release
      run('release', 'view', @tag, '--repo', @repository, '--json', 'tagName')
    rescue Failure
      run('release', 'create', @tag, '--repo', @repository, '--target', 'master', '--prerelease',
          '--title', 'Prebuilt converter-ffi libraries (rolling, content-keyed)',
          '--notes', 'Assets are published by .github/workflows/ffi-prebuilt.yml and consumed by scripts/ffi_prebuilt.rb. Do not edit by hand.')
    end

    def upload(paths)
      run('release', 'upload', @tag, '--repo', @repository, '--clobber', *paths)
    end

    def delete(name)
      run('release', 'delete-asset', @tag, name, '--repo', @repository, '--yes')
    end
  end

  # --- archive handling ------------------------------------------------------------------------
  def sha256(path)
    Digest::SHA256.file(path).hexdigest
  end

  def tar(*args)
    output, status = Open3.capture2e({ 'COPYFILE_DISABLE' => '1' }, 'tar', *args)
    raise Failure, "tar failed: #{output.strip[0, 300]}" unless status.success?

    output
  end

  def create_archive(stage, archive, manifest)
    File.write(File.join(stage, 'manifest.json'), JSON.pretty_generate(manifest))
    tar('-czf', archive, '-C', stage, '.')
    File.write("#{archive}.sha256", "#{sha256(archive)}  #{File.basename(archive)}\n")
  end

  def stage_files(stage, files)
    files.each do |relative, source|
      destination = File.join(stage, relative)
      FileUtils.mkdir_p(File.dirname(destination))
      FileUtils.cp(source, destination)
    end
  end

  def file_hashes(directory)
    Dir.glob(File.join(directory, '**', '*'), File::FNM_DOTMATCH).select { |path| File.file?(path) }.each_with_object({}) do |path, hashes|
      relative = path.delete_prefix("#{directory}/")
      hashes[relative] = sha256(path) unless relative == 'manifest.json'
    end
  end

  def package(root, name, profile, out)
    profile = profile_for(name, profile)
    library = library_path(root, name, profile)
    raise Failure, "No built library at #{library}" unless File.file?(library) && !File.symlink?(library)

    check_binary(library, target_config(name)[:cpu], target_config(name)[:format])
    key = key(root, name, profile)
    FileUtils.mkdir_p(out)
    archive = File.join(File.expand_path(out), asset_name(name, profile, key))
    Dir.mktmpdir('ffi-package-') do |stage|
      stage_files(stage, library_name(name) => library)
      manifest = { 'schema_version' => SCHEMA, 'kind' => 'ffi', 'target' => name, 'profile' => profile, 'key' => key,
                   'triple' => target_config(name)[:triple], 'features' => features_for(name), 'recipe' => RECIPE,
                   'rust' => rust_version(root), 'source_sha' => ENV.fetch('GITHUB_SHA', ''), 'files' => file_hashes(stage) }
      create_archive(stage, archive, manifest)
    end
    archive
  end

  # Directory under which a target's build keeps (and its consumer looks for) the eSpeak NG data.
  def espeak_base(name)
    name && target_config(name)[:espeak_base] || 'target/espeak-data'
  end

  def espeak_install(name)
    File.join(espeak_base(name), 'release/build/espeak-rs-sys-prebuilt/out/build/espeak-ng-data')
  end

  def locate_espeak_data(root, name = nil)
    Dir.glob(File.join(root, espeak_base(name), '**', 'out', 'build', 'espeak-ng-data', 'phontab')).sort.map { |path| File.dirname(path) }
       .find { |directory| ESPEAK_REQUIRED.all? { |file| File.file?(File.join(directory, file)) } }
  end

  def package_data(root, out)
    source = locate_espeak_data(root) or raise Failure, 'No complete eSpeak NG data under target/espeak-data'
    key = data_key(root)
    FileUtils.mkdir_p(out)
    archive = File.join(File.expand_path(out), data_asset_name(key))
    Dir.mktmpdir('ffi-package-') do |stage|
      FileUtils.cp_r(source, File.join(stage, 'espeak-ng-data'))
      manifest = { 'schema_version' => SCHEMA, 'kind' => 'espeak-data', 'key' => key, 'recipe' => RECIPE,
                   'rust' => rust_version(root), 'source_sha' => ENV.fetch('GITHUB_SHA', ''), 'files' => file_hashes(stage) }
      create_archive(stage, archive, manifest)
    end
    archive
  end

  # ELF64 little-endian header of the expected machine.
  def check_elf(path, cpu)
    header = File.binread(path, 20).to_s
    raise Failure, "#{File.basename(path)} is not a 64-bit little-endian ELF library" unless header.bytesize == 20 && header[0, 4] == "\x7fELF" && header.getbyte(4) == 2 && header.getbyte(5) == 1

    found = header[18, 2].unpack1('v')
    raise Failure, "#{File.basename(path)} has the wrong ELF machine #{found} (expected #{cpu})" unless found == ELF_MACHINE.fetch(cpu)
  end

  # Mach-O 64-bit little-endian header of the expected CPU; refuses a wrong-architecture download.
  # `format` is :elf for the Linux and Android libraries.
  def check_binary(path, cpu, format = nil)
    return check_elf(path, cpu) if format == :elf

    header = File.binread(path, 8).to_s
    magic, found = header.unpack('VV')
    raise Failure, "#{File.basename(path)} is not a 64-bit Mach-O library" unless magic == 0xfeedfacf
    raise Failure, "#{File.basename(path)} has the wrong CPU type 0x#{found.to_s(16)} (expected #{cpu})" unless found == MACHO_CPU.fetch(cpu)
  end

  # Names allowed in an archive, with no links, devices, absolute or parent paths.
  def inspect_archive(archive, allowed)
    raise Failure, 'Archive exceeds the size limit' if File.size(archive) > MAX_ARCHIVE_BYTES

    names = tar('-tzf', archive).lines.map(&:chomp).map { |line| line.sub(%r{\A\./}, '') }.reject { |line| line.empty? || line == '.' }
    kinds = tar('-tvzf', archive).lines.map { |line| line[0] }
    raise Failure, 'Archive contains a link or special file' unless kinds.all? { |kind| %w[- d].include?(kind) }

    names.each do |entry|
      parts = entry.sub(%r{/\z}, '').split('/')
      unsafe = entry.start_with?('/') || entry.include?("\0") || parts.any? { |part| part.empty? || %w[. ..].include?(part) }
      raise Failure, "Archive contains an unsafe path: #{entry}" if unsafe
      raise Failure, "Archive contains an unexpected path: #{entry}" unless allowed.call(entry.sub(%r{/\z}, ''))
    end
  end

  def extract_verified(archive, expected, kind, directory)
    allowed = lambda do |entry|
      entry == 'manifest.json' || (kind == 'ffi' ? entry == expected.fetch(:library) : entry == 'espeak-ng-data' || entry.start_with?('espeak-ng-data/'))
    end
    inspect_archive(archive, allowed)
    tar('-xzf', archive, '-C', directory)
    expanded = file_hashes(directory).keys.sum { |relative| File.size(File.join(directory, relative)) }
    raise Failure, 'Archive expands beyond the size limit' if expanded > MAX_EXPANDED_BYTES

    manifest = JSON.parse(File.read(File.join(directory, 'manifest.json')))
    raise Failure, 'Unsupported manifest schema' unless manifest['schema_version'] == SCHEMA && manifest['kind'] == kind
    raise Failure, 'Manifest key does not match the requested key' unless manifest['key'] == expected.fetch(:key)

    if kind == 'ffi'
      raise Failure, 'Manifest target or profile does not match' unless manifest['target'] == expected.fetch(:target) && manifest['profile'] == expected.fetch(:profile)
    end
    raise Failure, 'Payload hashes differ from the manifest' unless manifest['files'] == file_hashes(directory)
    if kind == 'espeak-data'
      raise Failure, 'eSpeak NG data is incomplete' unless ESPEAK_REQUIRED.all? { |file| File.file?(File.join(directory, 'espeak-ng-data', file)) }
    end
    manifest
  end

  def download_verified(client, name, directory)
    client.download([name, "#{name}.sha256"], directory)
    archive = File.join(directory, name)
    sidecar = File.join(directory, "#{name}.sha256")
    raise Failure, "Published asset #{name} is missing" unless File.file?(archive) && File.file?(sidecar)

    expected = File.read(sidecar)[/\A\h{64}/].to_s.downcase
    raise Failure, "Checksum file for #{name} is malformed" unless expected.length == 64
    raise Failure, "sha256 mismatch for #{name}: expected #{expected}, downloaded #{sha256(archive)}" unless sha256(archive) == expected

    archive
  end

  def atomic_install(source, destination)
    FileUtils.mkdir_p(File.dirname(destination))
    staged = File.join(File.dirname(destination), ".#{File.basename(destination)}.#{Process.pid}.tmp")
    begin
      FileUtils.cp(source, staged)
      File.rename(staged, destination)
    ensure
      FileUtils.rm_f(staged)
    end
  end

  def stamp_path(library)
    "#{library}.prebuilt.json"
  end

  # A local compile gets the same record as a downloaded prebuilt, so `check` covers both.
  def stamp(root, name, profile)
    library = library_path(root, name, profile_for(name, profile))
    raise Failure, "No built library at #{library}" unless File.file?(library)

    File.write(stamp_path(library), JSON.generate('key' => key(root, name, profile), 'library_sha256' => sha256(library)))
  end

  def current?(library, key)
    stamp = JSON.parse(File.read(stamp_path(library)))
    stamp['key'] == key && File.file?(library) && sha256(library) == stamp['library_sha256']
  rescue Errno::ENOENT, JSON::ParserError
    false
  end

  def espeak_present?(root, name = nil)
    !locate_espeak_data(root, name).nil?
  end

  def install_data(root, data_payload, name = nil)
    destination = File.join(root, espeak_install(name))
    FileUtils.mkdir_p(File.dirname(destination))
    staged = "#{destination}.#{Process.pid}.tmp"
    begin
      FileUtils.cp_r(File.join(data_payload, 'espeak-ng-data'), staged)
      FileUtils.rm_rf(destination)
      File.rename(staged, destination)
    ensure
      FileUtils.rm_rf(staged)
    end
  end

  # Install the matching prebuilt library (and eSpeak data when missing) or raise Failure.
  # Returns :current or :installed.
  def ensure_installed(root, name, profile, client: Gh.new, env: ENV, check: method(:check_binary))
    profile = profile_for(name, profile)
    config = target_config(name)
    features = features_for(name, env)
    raise Failure, 'Prebuilt libraries are published only with the Piper runtime' unless features == config.fetch(:features, %w[piper-runtime])

    library = library_path(root, name, profile)
    key = key(root, name, profile, features: features)
    needs_data = !espeak_present?(root, name)
    needs_library = !current?(library, key)
    return :current unless needs_library || needs_data

    Dir.mktmpdir('ffi-prebuilt-') do |work|
      payload = File.join(work, 'ffi')
      data_payload = File.join(work, 'data')
      FileUtils.mkdir_p([payload, data_payload, File.join(work, 'dl-ffi'), File.join(work, 'dl-data')])
      new_library = nil
      if needs_library
        archive = download_verified(client, asset_name(name, profile, key), File.join(work, 'dl-ffi'))
        extract_verified(archive, { key: key, target: name, profile: profile, library: library_name(name) }, 'ffi', payload)
        new_library = File.join(payload, library_name(name))
        check.call(new_library, config[:cpu], config[:format])
      end
      if needs_data
        dkey = data_key(root)
        data_archive = download_verified(client, data_asset_name(dkey), File.join(work, 'dl-data'))
        extract_verified(data_archive, { key: dkey }, 'espeak-data', data_payload)
      end
      # Everything verified: install the data first, then the library and its stamp.
      install_data(root, data_payload, name) if needs_data
      if needs_library
        atomic_install(new_library, library)
        File.write(stamp_path(library), JSON.pretty_generate('key' => key, 'target' => name, 'profile' => profile, 'library_sha256' => sha256(library)))
      end
    end
    :installed
  end

  # Targets whose current key has no published asset: [{target, profile, key, runner}].
  def plan(root, client: Gh.new)
    published = client.assets.map { |asset| asset['name'] }
    missing = []
    TARGETS.each do |name, config|
      config[:profiles].each do |profile|
        key = key(root, name, profile)
        next if published.include?(asset_name(name, profile, key))

        missing << { 'target' => name, 'profile' => profile, 'key' => key, 'runner' => config[:runner] }
      end
    end
    dkey = data_key(root)
    { 'targets' => missing, 'data_key' => dkey, 'data_missing' => !published.include?(data_asset_name(dkey)) }
  end

  def publish(directory, client: Gh.new)
    files = Dir.glob(File.join(directory, '**', '*.tar.gz')).sort
    raise Failure, "No archives to publish in #{directory}" if files.empty?

    files.each do |archive|
      sidecar = "#{archive}.sha256"
      raise Failure, "Missing checksum for #{File.basename(archive)}" unless File.file?(sidecar) && File.read(sidecar).start_with?(sha256(archive))
    end
    client.ensure_release
    client.upload(files.flat_map { |archive| [archive, "#{archive}.sha256"] })
    prune(client)
    files.map { |archive| File.basename(archive) }
  end

  # Keep the newest KEEP_KEYS archives per target/profile (and per data kind); drop older ones with their sidecars.
  def prune(client)
    groups = client.assets.select { |asset| asset['name'].end_with?('.tar.gz') }.group_by do |asset|
      asset['name'].sub(/-\h{#{KEY_LENGTH}}\.tar\.gz\z/, '')
    end
    groups.each_value do |assets|
      assets.sort_by { |asset| asset['createdAt'].to_s }.reverse.drop(KEEP_KEYS).each do |asset|
        client.delete(asset['name'])
        client.delete("#{asset['name']}.sha256")
      end
    end
  end

  def parse_options(argv)
    options = {}
    OptionParser.new do |parser|
      parser.on('--profile P') { |value| options[:profile] = value }
      parser.on('--out DIR') { |value| options[:out] = value }
      parser.on('--root PATH') { |value| options[:root] = File.expand_path(value) }
      parser.on('--json') { options[:json] = true }
    end.parse!(argv)
    options
  end

  def main(argv, env: ENV, client: nil, applicable: method(:host_applicable?))
    command = argv.shift
    options = parse_options(argv)
    root = options[:root] || File.expand_path('..', __dir__)
    case command
    when 'key'
      name = argv.shift
      puts key(root, name, options[:profile])
    when 'check'
      name = argv.shift
      library = library_path(root, name, profile_for(name, options[:profile]))
      return 1 unless current?(library, key(root, name, options[:profile]))
    when 'stamp'
      stamp(root, argv.shift, options[:profile])
    when 'ensure'
      return 3 unless enabled?(env)

      name = argv.shift
      unless applicable.call(name)
        warn "ffi-prebuilt: #{name} is not provided for this host; building locally"
        return 3
      end
      result = ensure_installed(root, name, options[:profile], client: client || Gh.new, env: env)
      puts "ffi-prebuilt: HIT: #{result == :current ? 'already installed' : 'installed verified prebuilt'} #{name} (#{profile_for(name, options[:profile])})"
    when 'package'
      puts package(root, argv.shift, options[:profile], options.fetch(:out))
    when 'package-data'
      puts package_data(root, options.fetch(:out))
    when 'plan'
      result = plan(root, client: client || Gh.new)
      puts options[:json] ? JSON.generate(result) : result['targets'].map { |entry| "#{entry['target']}:#{entry['profile']}" }.join(' ')
    when 'publish'
      puts publish(argv.shift || options.fetch(:out), client: client || Gh.new)
    else
      warn 'Usage: ffi_prebuilt.rb key|check|stamp|ensure|package|package-data|plan|publish ...'
      return 2
    end
    0
  rescue Failure, KeyError, OptionParser::ParseError, SystemCallError, JSON::ParserError => error
    warn "ffi-prebuilt: #{'MISS: ' if command == 'ensure'}#{error.message}#{'; building locally' if command == 'ensure'}"
    command == 'ensure' ? 1 : 2
  end

  def host_applicable?(name)
    host = target_config(name)[:host]
    os = case RbConfig::CONFIG['host_os']
         when /darwin/ then 'darwin'
         when /linux/ then 'linux'
         else 'other'
         end
    return false unless os == host.first

    host.length == 1 || RbConfig::CONFIG['host_cpu'].sub('amd64', 'x86_64') == host.last
  end
end

exit FfiPrebuilt.main(ARGV) if $PROGRAM_NAME == __FILE__
