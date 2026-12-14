# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'minitest/autorun'
require 'open3'
require 'tmpdir'
require_relative 'ffi_prebuilt'

# Host-only contract tests: a real Git fixture, real tar archives, a directory standing in for
# the GitHub release. No network, compiler or Apple service is used.
class FfiPrebuiltTest < Minitest::Test
  P = FfiPrebuilt
  X86_HEADER = [0xfeedfacf, 0x01000007].pack('VV')
  ARM_HEADER = [0xfeedfacf, 0x0100000c].pack('VV')
  # ELF64 little-endian: magic, class 2, data 1, then e_machine at byte 18.
  def elf_header(machine) = "\x7fELF".b + [2, 1, 1, 0].pack('C4') + ("\0" * 8) + [3, machine].pack('vv')
  ELF_X86 = 62
  ELF_ARM64 = 183

  # Stands in for `gh release`: a directory of assets with upload order as creation time.
  class FakeRelease
    attr_reader :directory, :downloads, :deleted

    def initialize(directory)
      @directory = directory
      @downloads = 0
      @deleted = []
      @clock = 0
      @created = {}
    end

    def assets
      Dir.children(@directory).sort.map { |name| { 'name' => name, 'createdAt' => format('%08d', @created.fetch(name, 0)) } }
    end

    def download(names, destination)
      @downloads += 1
      names.each do |name|
        source = File.join(@directory, name)
        raise P::Failure, "no assets match #{name}" unless File.file?(source)

        FileUtils.cp(source, File.join(destination, name))
      end
    end

    def ensure_release; end

    def upload(paths)
      paths.each do |path|
        @created[File.basename(path)] = (@clock += 1)
        FileUtils.cp(path, File.join(@directory, File.basename(path)))
      end
    end

    def delete(name)
      @deleted << name
      FileUtils.rm_f(File.join(@directory, name))
    end
  end

  class OfflineClient
    def assets = raise(P::Failure, 'gh is not installed')
    def download(*) = raise(P::Failure, 'gh is not installed')
  end

  def setup
    @base = File.realpath(Dir.mktmpdir('ffi-prebuilt-test-'))
    @root = make_checkout(File.join(@base, 'checkout'))
    @release_dir = File.join(@base, 'release')
    FileUtils.mkdir_p(@release_dir)
    @release = FakeRelease.new(@release_dir)
  end

  def teardown
    FileUtils.remove_entry(@base)
  end

  def write(root, relative, content)
    path = File.join(root, relative)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
  end

  def make_checkout(root)
    FileUtils.mkdir_p(root)
    system('git', 'init', '-q', root, exception: true)
    write(root, 'mise.toml', "[tools]\nnode = \"26.14.0\"\nrust = \"1.100.1\"\n")
    write(root, 'Cargo.toml', "[workspace]\nmembers = []\n")
    write(root, 'Cargo.lock', "version = 4\n")
    write(root, 'crates/converter-core/src/lib.rs', "pub fn a() {}\n")
    write(root, 'crates/converter-core/tests/it.rs', "fn t() {}\n")
    write(root, 'crates/converter-core/README.md', "docs\n")
    write(root, 'native/vendor/espeak-rs-sys/build.rs', "fn main() {}\n")
    write(root, 'ios/EpubToMp3/App.swift', "swift\n")
    root
  end

  def key(root = @root, target = 'macos-x86_64', profile = nil, **options)
    P.key(root, target, profile, **options)
  end

  # --- key stability ----------------------------------------------------------------------

  def test_key_is_stable_and_independent_of_the_checkout_path
    copy = make_checkout(File.join(@base, 'other-worktree'))
    assert_equal key, key
    assert_equal key, key(copy)
    assert_match(/\A\h{32}\z/, key)
  end

  def test_key_changes_with_every_input_that_changes_the_binary
    base = key
    write(@root, 'crates/converter-core/src/lib.rs', "pub fn a() { 1; }\n")
    refute_equal base, key
    changed = key
    write(@root, 'Cargo.lock', "version = 4\n# bump\n")
    refute_equal changed, key
    changed = key
    write(@root, 'mise.toml', "[tools]\nrust = \"1.101.0\"\n")
    refute_equal changed, key
    changed = key
    write(@root, 'native/vendor/espeak-rs-sys/new.c', "int x;\n")
    refute_equal changed, key, 'a new untracked native source must change the key'
  end

  def test_key_changes_with_target_profile_and_features_but_not_with_unrelated_files
    base = key(@root, 'ios-simulator-x86_64', 'release')
    refute_equal base, key(@root, 'ios-simulator-x86_64', 'debug')
    refute_equal base, key(@root, 'macos-x86_64')
    refute_equal base, key(@root, 'ios-simulator-x86_64', 'release', features: [])
    write(@root, 'crates/converter-core/README.md', "other docs\n")
    write(@root, 'crates/converter-core/tests/it.rs', "fn t2() {}\n")
    write(@root, 'ios/EpubToMp3/App.swift', "other swift\n")
    write(@root, 'mise.toml', "[tools]\nnode = \"27.0.0\"\nrust = \"1.100.1\"\n")
    assert_equal base, key(@root, 'ios-simulator-x86_64', 'release')
  end

  def test_unknown_target_and_profile_are_refused
    assert_raises(P::Failure) { key(@root, 'windows') }
    assert_raises(P::Failure) { key(@root, 'ios-device', 'debug') }
  end

  # --- Linux and Android targets ----------------------------------------------------------

  def test_linux_and_android_targets_have_their_own_keys_and_android_tracks_its_build_scripts
    linux = key(@root, 'linux-x86_64')
    android = key(@root, 'android-arm64')
    refute_equal linux, android
    refute_equal linux, key(@root, 'macos-x86_64')
    write(@root, 'scripts/build_converter_ffi_android.rb', "# v1\n")
    system('git', '-C', @root, 'add', '-A', exception: true)
    changed = key(@root, 'android-arm64')
    write(@root, 'scripts/build_converter_ffi_android.rb', "# v2\n")
    refute_equal changed, key(@root, 'android-arm64')
    assert_equal linux, key(@root, 'linux-x86_64'), 'the Android build script must not change the Linux key'
  end

  def test_linux_prebuilt_is_installed_and_a_wrong_machine_library_is_refused
    publish_from_ci(name: 'linux-x86_64', header: elf_header(ELF_X86))
    assert_equal :installed, ensure_here('linux-x86_64')
    library = P.library_path(@root, 'linux-x86_64', 'release')
    assert_equal elf_header(ELF_X86) + 'lib-bytes', File.binread(library)
    assert File.file?(File.join(@root, 'target/flutter-Linux-x86_64/release/build/espeak-rs-sys-prebuilt/out/build/espeak-ng-data/phondata')),
           'the Linux data lands where the CMake staging step looks for it'
    assert_equal :current, ensure_here('linux-x86_64')
    error = assert_raises(P::Failure) { P.check_binary(library, 'aarch64', :elf) }
    assert_match(/wrong ELF machine 62/, error.message)
    assert_raises(P::Failure) { P.check_binary(library, 'x86_64') }
  end

  def test_android_arm64_prebuilt_lands_where_the_jni_build_writes_and_refuses_x86_elf
    publish_from_ci(name: 'android-arm64', header: elf_header(ELF_ARM64))
    assert_equal :installed, ensure_here('android-arm64')
    library = P.library_path(@root, 'android-arm64', 'release')
    assert library.end_with?('target/piper-android/aarch64-linux-android/release/libconverter_ffi.so')
    assert_equal elf_header(ELF_ARM64) + 'lib-bytes', File.binread(library)
    File.binwrite(library, elf_header(ELF_X86) + 'x')
    assert_raises(P::Failure) { P.package(@root, 'android-arm64', nil, File.join(@base, 'bad')) }
  end

  def test_piper_off_refuses_android_and_linux_prebuilts
    publish_from_ci(name: 'linux-x86_64', header: elf_header(ELF_X86))
    assert_raises(P::Failure) { ensure_here('linux-x86_64', env: { 'CONVERTER_FFI_ENABLE_PIPER' => '0' }) }
  end

  # --- publish and install ----------------------------------------------------------------

  def build_outputs(root, name: 'macos-x86_64', profile: nil, header: X86_HEADER, payload: 'lib-bytes')
    File.binwrite(P.library_path(root, name, P.profile_for(name, profile)).tap { |path| FileUtils.mkdir_p(File.dirname(path)) }, header + payload)
    data = File.join(root, 'target/espeak-data/debug/build/espeak-rs-sys-abc/out/build/espeak-ng-data')
    FileUtils.mkdir_p(File.join(data, 'sub'))
    File.write(File.join(data, 'phontab'), 'tab')
    File.write(File.join(data, 'phondata'), 'data')
    File.write(File.join(data, 'sub', 'x_dict'), 'dict')
  end

  def publish_from_ci(name: 'macos-x86_64', profile: nil, **options)
    producer = make_checkout(File.join(@base, "producer-#{name}-#{profile}-#{rand(10_000)}"))
    FileUtils.cp_r(File.join(@root, '.'), producer)
    build_outputs(producer, name: name, profile: profile, **options)
    out = File.join(@base, "out-#{rand(10_000)}")
    P.package(producer, name, profile, out)
    P.package_data(producer, out)
    P.publish(out, client: @release)
    producer
  end

  def ensure_here(name = 'macos-x86_64', profile = nil, client: @release, env: {})
    P.ensure_installed(@root, name, profile, client: client, env: env)
  end

  def test_published_library_is_installed_verified_and_then_reported_current
    publish_from_ci
    assert_equal :installed, ensure_here
    library = P.library_path(@root, 'macos-x86_64', 'release')
    assert_equal X86_HEADER + 'lib-bytes', File.binread(library)
    assert File.file?(File.join(@root, P::ESPEAK_INSTALL, 'phondata'))
    assert File.file?(File.join(@root, P::ESPEAK_INSTALL, 'sub', 'x_dict'))
    downloads = @release.downloads
    assert_equal :current, ensure_here
    assert_equal downloads, @release.downloads, 'a current install must not download again'
  end

  def test_a_source_edit_misses_the_published_key_and_leaves_the_existing_library_alone
    publish_from_ci
    write(@root, 'crates/converter-core/src/lib.rs', "pub fn edited() {}\n")
    library = P.library_path(@root, 'macos-x86_64', 'release')
    FileUtils.mkdir_p(File.dirname(library))
    File.binwrite(library, 'local build')
    assert_raises(P::Failure) { ensure_here }
    assert_equal 'local build', File.binread(library)
  end

  def test_missing_release_or_offline_falls_back_to_a_local_build_without_touching_anything
    write(@root, 'crates/converter-core/src/lib.rs', "pub fn edited() {}\n")
    assert_equal 1, P.main(%w[ensure macos-x86_64 --root] + [@root], env: {}, client: @release, applicable: ->(_) { true })
    assert_equal 1, P.main(%w[ensure macos-x86_64 --root] + [@root], env: {}, client: OfflineClient.new, applicable: ->(_) { true })
    refute File.exist?(File.join(@root, 'target'))
  end

  def test_sha256_mismatch_is_rejected_and_nothing_is_installed
    publish_from_ci
    asset = Dir.children(@release_dir).find { |name| name.start_with?('ffi-macos-x86_64-release-') && name.end_with?('.tar.gz.sha256') }
    File.write(File.join(@release_dir, asset), "#{'0' * 64}  #{asset.delete_suffix('.sha256')}\n")
    error = assert_raises(P::Failure) { ensure_here }
    assert_match(/sha256 mismatch/, error.message)
    refute File.exist?(P.library_path(@root, 'macos-x86_64', 'release'))
    refute File.exist?(File.join(@root, P::ESPEAK_INSTALL))
  end

  def test_tampered_archive_with_a_matching_sidecar_is_rejected_by_the_manifest_hashes
    producer = publish_from_ci
    name = P.asset_name('macos-x86_64', 'release', P.key(producer, 'macos-x86_64', nil))
    archive = File.join(@release_dir, name)
    Dir.mktmpdir('tamper-') do |dir|
      system('tar', '-xzf', archive, '-C', dir, exception: true)
      File.binwrite(File.join(dir, 'libconverter_ffi.dylib'), X86_HEADER + 'evil')
      system('tar', '-czf', archive, '-C', dir, '.', exception: true)
    end
    File.write("#{archive}.sha256", "#{P.sha256(archive)}  #{name}\n")
    error = assert_raises(P::Failure) { ensure_here }
    assert_match(/Payload hashes differ/, error.message)
    refute File.exist?(P.library_path(@root, 'macos-x86_64', 'release'))
  end

  def test_an_archive_published_under_another_key_is_rejected
    publish_from_ci
    other = make_checkout(File.join(@base, 'other'))
    write(other, 'crates/converter-core/src/lib.rs', "pub fn other() {}\n")
    build_outputs(other)
    out = File.join(@base, 'other-out')
    foreign = P.package(other, 'macos-x86_64', nil, out)
    wanted = File.join(@release_dir, P.asset_name('macos-x86_64', 'release', key))
    FileUtils.cp(foreign, wanted)
    File.write("#{wanted}.sha256", "#{P.sha256(wanted)}  #{File.basename(wanted)}\n")
    assert_match(/key does not match/, assert_raises(P::Failure) { ensure_here }.message)
  end

  def test_wrong_cpu_library_is_rejected
    producer = make_checkout(File.join(@base, 'arm-producer'))
    FileUtils.cp_r(File.join(@root, '.'), producer)
    build_outputs(producer, header: ARM_HEADER)
    assert_match(/wrong CPU/, assert_raises(P::Failure) { P.package(producer, 'macos-x86_64', nil, File.join(@base, 'arm-out')) }.message)
  end

  def test_archives_with_links_or_unsafe_paths_are_rejected
    Dir.mktmpdir('evil-') do |dir|
      File.write(File.join(dir, 'manifest.json'), '{}')
      File.symlink('/etc/passwd', File.join(dir, 'libconverter_ffi.dylib'))
      archive = File.join(@base, 'evil.tar.gz')
      system('tar', '-czf', archive, '-C', dir, '.', exception: true)
      assert_match(/link or special/, assert_raises(P::Failure) { P.inspect_archive(archive, ->(_) { true }) }.message)
    end
    Dir.mktmpdir('extra-') do |dir|
      File.write(File.join(dir, 'manifest.json'), '{}')
      File.write(File.join(dir, 'surprise'), 'x')
      archive = File.join(@base, 'extra.tar.gz')
      system('tar', '-czf', archive, '-C', dir, '.', exception: true)
      allowed = ->(entry) { %w[manifest.json libconverter_ffi.dylib].include?(entry) }
      assert_match(/unexpected path/, assert_raises(P::Failure) { P.inspect_archive(archive, allowed) }.message)
    end
  end

  def test_opt_out_and_unsupported_host_never_contact_the_release
    client = Object.new
    def client.method_missing(*) = raise('the release must not be contacted')
    def client.respond_to_missing?(*) = true
    assert_equal 3, P.main(%w[ensure macos-x86_64 --root] + [@root], env: { 'EPUB2MP3_FFI_PREBUILT' => '0' }, client: client)
    refute P.enabled?('EPUB2MP3_FFI_PREBUILT' => '0')
    assert P.enabled?({})
    assert_equal 1, P.main(%w[ensure macos-x86_64 --root] + [@root], env: { "CONVERTER_FFI_ENABLE_PIPER" => "0" }, client: @release, applicable: ->(_) { true })
    assert_equal [], Dir.glob(File.join(@root, 'target', '**', '*')).select { |path| File.file?(path) }
  end

  def test_existing_local_espeak_data_is_kept
    publish_from_ci
    local = File.join(@root, 'target/espeak-data/debug/build/espeak-rs-sys-local/out/build/espeak-ng-data')
    FileUtils.mkdir_p(local)
    File.write(File.join(local, 'phontab'), 'local')
    File.write(File.join(local, 'phondata'), 'local')
    ensure_here
    refute File.exist?(File.join(@root, P::ESPEAK_INSTALL))
    assert_equal 'local', File.read(File.join(local, 'phontab'))
  end

  # --- plan, publish, prune ---------------------------------------------------------------

  def test_plan_lists_only_targets_without_a_published_asset
    plan = P.plan(@root, client: @release)
    assert_equal %w[android-arm64:release ios-device:release ios-simulator-x86_64:debug ios-simulator-x86_64:release linux-x86_64:release macos-x86_64:release],
                 plan['targets'].map { |entry| "#{entry['target']}:#{entry['profile']}" }.sort
    assert plan['data_missing']
    publish_from_ci
    plan = P.plan(@root, client: @release)
    refute(plan['targets'].any? { |entry| entry['target'] == 'macos-x86_64' })
    refute plan['data_missing']
  end

  def test_publish_requires_matching_checksums_and_prunes_old_keys
    out = File.join(@base, 'prune-out')
    6.times do |index|
      producer = make_checkout(File.join(@base, "p#{index}"))
      write(producer, 'crates/converter-core/src/lib.rs', "pub fn v#{index}() {}\n")
      build_outputs(producer, payload: "v#{index}")
      FileUtils.rm_rf(out)
      P.package(producer, 'macos-x86_64', nil, out)
      P.publish(out, client: @release)
    end
    archives = @release.assets.map { |asset| asset['name'] }.select { |name| name.end_with?('.tar.gz') }
    assert_equal P::KEEP_KEYS, archives.length
    assert_equal 2 * 2, @release.deleted.length, 'two archives and their sidecars were pruned'

    FileUtils.rm_rf(out)
    producer = make_checkout(File.join(@base, 'bad'))
    build_outputs(producer)
    archive = P.package(producer, 'macos-x86_64', nil, out)
    File.write("#{archive}.sha256", "#{'1' * 64}  x\n")
    assert_raises(P::Failure) { P.publish(out, client: @release) }
  end

  def test_workflow_and_tasks_use_the_same_entrypoint_and_opt_out
    root = File.expand_path('..', __dir__)
    mise = File.read(File.join(root, 'mise.toml'))
    %w[macos-x86_64 ios-device ios-simulator-x86_64].each do |name|
      assert_match(/ffi_prebuilt\.rb ensure #{name}/, mise, "#{name} must try the prebuilt before compiling")
    end
    workflow = File.read(File.join(root, '.github/workflows/ffi-prebuilt.yml'))
    assert_includes workflow, 'EPUB2MP3_FFI_PREBUILT: \'0\''
    assert_includes workflow, 'scripts/ffi_prebuilt.rb publish'
  end

  # Each run holds up to three macOS runners; PR checks queued 15 minutes behind master pushes.
  # Pull requests supersede older runs; a running master publish finishes, because cancelling it on
  # every merge left master without a current prebuilt during merge bursts.
  def test_workflow_never_queues_macos_runners_for_prs_and_supersedes_older_runs
    require 'yaml'
    workflow = YAML.load_file(File.join(File.expand_path('..', __dir__), '.github/workflows/ffi-prebuilt.yml'))
    assert_equal "${{ github.event_name == 'pull_request' }}", workflow.fetch('concurrency').fetch('cancel-in-progress')
    plan = workflow.fetch('jobs').fetch('plan').fetch('steps').find { |step| step['id'] == 'plan' }
    assert_includes plan.fetch('run'), 'pull_request', 'the plan must switch the macOS targets off for pull requests'
    refute_equal "${{ github.event_name != 'push' }}", plan.fetch('env').fetch('FORCE'),
                 'a pull request must not force every target; only a manual dispatch does'
  end
end
