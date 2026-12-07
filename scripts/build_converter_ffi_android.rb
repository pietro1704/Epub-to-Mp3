#!/usr/bin/env ruby
# Build the shared Piper/JNI artifact under the existing native-work lease.
require_relative 'native_job'
root = File.expand_path('..', __dir__)
build_root = File.join(root, 'target', 'piper-android')
data_root = File.join(root, 'target', 'espeak-data')
NativeJob.build_entrypoint(__FILE__, ARGV, build_dir: [build_root, data_root])
require 'digest'
require 'json'
require 'rbconfig'
require 'fileutils'
require_relative 'fetch_onnxruntime_android'
require_relative 'ffi_prebuilt'

Dir.chdir(root)
ort_directory = AndroidOnnxRuntime.ensure_runtime(already_locked: true)
host = case RbConfig::CONFIG['host_os']
       when /darwin/ then 'darwin-x86_64'
       when /linux/ then 'linux-x86_64'
       else abort 'Unsupported Android NDK build host'
       end
ndk = ENV.fetch('ANDROID_NDK_HOME', File.expand_path('~/.local/share/mise/installs/android-sdk/11.0/ndk/28.2.13676358'))
toolchain = File.join(ndk, 'toolchains', 'llvm', 'prebuilt', host)
clang = File.join(toolchain, 'bin', 'aarch64-linux-android24-clang')
abort "Install the Android NDK first: #{clang}" unless File.executable?(clang)
target = 'aarch64-linux-android'
target_library = File.join(build_root, target, 'release', 'libconverter_ffi.so')
write_runtime_manifest = lambda do |library|
  File.write("#{library}.runtime.json", JSON.pretty_generate({ 'target' => target, 'features' => ['android-jni', 'piper-runtime'], 'ort_api' => 23, 'sha256' => Digest::SHA256.file(library).hexdigest, 'ndk' => ndk, 'ort_directory' => ort_directory, 'ort_sha256' => AndroidOnnxRuntime::LIBRARY_SHA256 }))
end
# A verified CI-built library with this source's content key replaces the Cargo compile; any miss,
# offline run or failed check builds locally as before (EPUB2MP3_FFI_PREBUILT=0 opts out).
if FfiPrebuilt.enabled? && FfiPrebuilt.host_applicable?('android-arm64')
  begin
    installed = FfiPrebuilt.ensure_installed(root, 'android-arm64', nil)
    write_runtime_manifest.call(target_library)
    puts "Using verified prebuilt Piper/JNI Android artifact (#{installed}): #{target_library}"
    exit 0
  rescue FfiPrebuilt::Failure, SystemCallError, JSON::ParserError => error
    warn "ffi-prebuilt: #{error.message}; building locally"
  end
end
# mise may put a standalone rustc before rustup's proxies. Match cargo and rustc
# explicitly so cross-target standard libraries come from the same toolchain.
sysroot = IO.popen(['mise', 'exec', '--', 'rustc', '--print', 'sysroot'], &:read).strip
abort 'Could not resolve the project Rust compiler' unless $?.success? && File.executable?(File.join(sysroot, 'bin', 'rustc'))
# Host tools create architecture-independent phonemizer data; never run target ELF tools on the Mac.
data_env = %w[SDKROOT CC CXX AR CFLAGS CXXFLAGS CMAKE_TOOLCHAIN_FILE CMAKE_GENERATOR CMAKE_MAKE_PROGRAM ORT_LIB_LOCATION ORT_IOS_LINK BINDGEN_EXTRA_CLANG_ARGS CARGO_ENCODED_RUSTFLAGS].to_h { |key| [key, nil] }
data_env['RUSTC'] = File.join(sysroot, 'bin', 'rustc')
# Three jobs on a local Linux host, one on the Mac and on hosted runners.
jobs = NativeJob.local_build_jobs.to_s
exit($?.exitstatus || 1) unless system(data_env, 'mise', 'exec', '--', 'cargo', 'build', '-p', 'espeak-rs-sys', '--features', 'compile-espeak-intonations', '--target-dir', data_root, '--jobs', jobs, **NativeJob.child_options)
environment = data_env.merge(
  'ANDROID_NDK_HOME' => ndk, 'ANDROID_NDK_ROOT' => ndk,
  'PATH' => "#{File.join(toolchain, 'bin')}:#{ENV.fetch('PATH')}",
  'CC_aarch64_linux_android' => clang,
  'CXX_aarch64_linux_android' => File.join(toolchain, 'bin', 'aarch64-linux-android24-clang++'),
  'AR_aarch64_linux_android' => File.join(toolchain, 'bin', 'llvm-ar'),
  'CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER' => clang,
  'BINDGEN_EXTRA_CLANG_ARGS_aarch64_linux_android' => "--target=arm64-linux-android24 --sysroot=#{File.join(toolchain, 'sysroot')} -include stdio.h",
  'CFLAGS_aarch64_linux_android' => "--sysroot=#{File.join(toolchain, 'sysroot')}",
  'CMAKE_TOOLCHAIN_FILE_aarch64_linux_android' => File.join(ndk, 'build', 'cmake', 'android.toolchain.cmake'),
  'CMAKE_GENERATOR' => 'Ninja',
  'CC' => nil, 'TARGET_CC' => nil,
  'HOST_CC' => host == 'darwin-x86_64' ? '/usr/bin/clang' : 'cc',
  'HOST_CXX' => host == 'darwin-x86_64' ? '/usr/bin/clang++' : 'c++',
  'ORT_LIB_LOCATION' => ort_directory,
  'ORT_PREFER_DYNAMIC_LINK' => '1',
  'ORT_SKIP_DOWNLOAD' => '1',
  'CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS' => '-C link-arg=-Wl,-z,defs'
)
command = ['mise', 'exec', '--', 'cargo', 'build', '-p', 'converter-ffi', '--features', 'android-jni,piper-runtime', '--release', '--target', target, '--target-dir', build_root, '--jobs', jobs]
exit($?.exitstatus || 1) unless system(environment, *command, **NativeJob.child_options)
library = File.join(build_root, target, 'release', 'libconverter_ffi.so')
abort 'Cargo did not produce the Android converter library' unless File.file?(library)
write_runtime_manifest.call(library)
puts "Built Piper/JNI Android artifact: #{library}"
