# frozen_string_literal: true

require 'minitest/autorun'
require 'open3'
require 'tmpdir'

# GitHub-hosted runners are disposable VMs, so their build jobs follow the
# native_job.rb hosted allowance (or an explicit 3 for xcodebuild) instead of a
# serial pin. Test execution stays serial and local runs keep a single job.
class CiHostedParallelismTest < Minitest::Test
  ROOT = File.expand_path('..', __dir__)

  def workflow(name) = File.read(File.join(ROOT, '.github/workflows', name))

  def test_hosted_workflows_no_longer_pin_one_build_job
    %w[cli-faber-golden converter-ffi native-hook-safety].each do |name|
      text = workflow("#{name}.yml")
      refute_match(/CARGO_BUILD_JOBS|CMAKE_BUILD_PARALLEL_LEVEL/, text, name)
      refute_match(/--jobs 1/, text, name)
    end
    refute_includes workflow('flutter-rust-faber.yml'), '--jobs 1'
  end

  def test_xcode_builds_use_three_jobs_with_serial_tests
    %w[faber-integration native-ffi-test-isolation].each do |name|
      text = workflow("#{name}.yml")
      assert_includes text, '-jobs 3 -parallel-testing-enabled NO', name
      refute_includes text, '-jobs 1', name
    end
  end

  def test_cli_package_follows_the_hosted_allowance_and_windows_stays_serial
    source = File.read(File.join(ROOT, 'scripts/package_rust_cli.rb'))
    assert_includes source, "'--jobs', (windows ? 1 : NativeJob.build_jobs).to_s"
    desktop = File.read(File.join(ROOT, 'scripts/build_flutter_desktop.rb'))
    assert_includes desktop, 'Gem.win_platform? ? (hosted ? Etc.nprocessors.clamp(1, 4) : 1) : NativeJob.local_build_jobs'
    assert_includes desktop, 'ENV["RUNNER_ENVIRONMENT"] == "github-hosted"'
  end

  # One source of truth for local compiler jobs: NativeJob (3 on a local Linux
  # host such as Arch, 1 on the Mac and on Linux hosted runners for these drivers).
  def test_local_native_drivers_take_their_job_count_from_native_job
    android = File.read(File.join(ROOT, 'scripts/build_converter_ffi_android.rb'))
    refute_includes android, "'--jobs', '1'"
    assert_equal 2, android.scan("'--jobs', jobs").size
    assert_includes android, 'jobs = NativeJob.local_build_jobs.to_s'
    cmake = File.read(File.join(ROOT, 'flutter_app/cmake/converter_runtime.cmake'))
    refute_match(/JOBS=1|PARALLEL_LEVEL=1|--jobs 1/, cmake)
    assert_includes cmake, '$ENV{CONVERTER_RUNTIME_BUILD_JOBS}'
  end

  # Configure only (no compiler runs): the generated cargo command carries the
  # driver's job count, and a direct CMake run without it stays serial.
  def test_desktop_runtime_cargo_command_uses_the_driver_job_count
    tools = %w[cmake cargo].map { |tool| system('sh', '-c', "command -v #{tool}", out: File::NULL) }
    skip 'cmake and cargo are required to configure the desktop runtime' unless tools.all?
    { '3' => '--jobs 3', nil => '--jobs 1', '0' => '--jobs 1', 'x' => '--jobs 1' }.each do |value, flag|
      Dir.mktmpdir('converter-runtime-jobs-') do |directory|
        File.write(File.join(directory, 'CMakeLists.txt'), <<~CMAKE)
          cmake_minimum_required(VERSION 3.13)
          project(fixture LANGUAGES NONE)
          set(BINARY_NAME fixture)
          add_custom_target(fixture)
          include("#{File.join(ROOT, 'flutter_app/cmake/converter_runtime.cmake')}")
        CMAKE
        build = File.join(directory, 'build')
        environment = { 'CONVERTER_RUNTIME_BUILD_JOBS' => value, 'CARGO_BUILD_JOBS' => '7' }
        output, status = Open3.capture2e(environment, 'cmake', '-S', directory, '-B', build, '-G', 'Unix Makefiles')
        assert status.success?, output
        rules = Dir.glob(File.join(build, '**', 'build.make')).map { |path| File.read(path) }.join
        assert_includes rules, "#{flag} ", value.inspect
        assert_includes rules, "CMAKE_BUILD_PARALLEL_LEVEL=#{flag.split.last}", value.inspect
        refute_includes rules, 'CARGO_BUILD_JOBS=7', value.inspect
      end
    end
  end
end
