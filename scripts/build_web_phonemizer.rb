#!/usr/bin/env ruby
# frozen_string_literal: true

# Rebuilds the web client's phonemizer (piper_phonemize.js/.wasm/.data) from source and
# refreshes the native reference the web test compares it with.
#
# The phonemizer is eSpeak NG compiled to WebAssembly together with piper-phonemize. It
# is built from the eSpeak NG snapshot vendored in native/vendor/espeak-rs-sys, the same
# 724808c Piper 1.5 voices were trained with and the native clients phonemize with, so
# every client hands the voice the same phoneme ids.
#
# Requires an activated-able emsdk (EMSDK or ~/emsdk), cmake, ninja and a C++17 compiler.
# It compiles C and C++: run it through the native build lease on a build host, never on
# the 8 GiB Mac:
#   ruby scripts/native_job.rb --wait 3600 build -- ruby scripts/build_web_phonemizer.rb
#
#   ruby scripts/build_web_phonemizer.rb [--work DIR]   build and publish the artifacts
#   ruby scripts/build_web_phonemizer.rb --reference    only refresh native_reference.json

require 'digest'
require 'fileutils'
require 'json'
require 'open3'
require 'optparse'
require 'tmpdir'

module BuildWebPhonemizer
  ROOT = File.expand_path('..', __dir__)
  ESPEAK = File.join(ROOT, 'native/vendor/espeak-rs-sys/espeak-ng')
  PUBLISHED = File.join(ROOT, 'ruby_app/rails_gateway/browser_runtime/phonemizer')
  REFERENCE = File.join(PUBLISHED, 'native_reference.json')
  ESPEAK_COMMIT = '724808c5a83f9ef95fdd0db886ba7ba537ff224a'
  PIPER_PHONEMIZE_URL = 'https://github.com/wide-video/piper-phonemize.git'
  PIPER_PHONEMIZE_COMMIT = 'cfff8e52ebaea37c7e953ae2d06b174acb827ac4'
  ARTIFACTS = %w[piper_phonemize.js piper_phonemize.wasm piper_phonemize.data].freeze
  # Options the vendored CMake project needs to be a phonemizer only: no audio output,
  # no synthesis back ends. COMPILE_INTONATIONS is off for the WebAssembly build because
  # the data comes from the host build, which can run the compiler.
  ESPEAK_OPTIONS = %w[
    -DCMAKE_BUILD_TYPE=Release -DUSE_ASYNC=OFF -DUSE_MBROLA=OFF -DUSE_LIBSONIC=OFF
    -DUSE_LIBPCAUDIO=OFF -DESPEAK_COMPAT=OFF
  ].freeze
  # Emscripten's musl declares the isw*() functions that eSpeak's wctype shim turns into
  # macros, and only exposes le16toh() with _GNU_SOURCE. Pre-including the headers keeps
  # the vendored sources untouched.
  WASM_C_FLAGS = '-O3 -D_GNU_SOURCE -include wchar.h -include endian.h'
  # The web runtime runs in a window or a module worker only.
  LINK_OPTIONS = [
    '-s INVOKE_RUN=0', '-s MODULARIZE=1', '-s EXPORT_NAME=createPiperPhonemize',
    '-s "EXPORTED_FUNCTIONS=[_main]"', '-s "EXPORTED_RUNTIME_METHODS=[callMain,FS]"',
    '-s ALLOW_MEMORY_GROWTH=1', '-s ENVIRONMENT=web,worker'
  ].freeze

  module_function

  def sh(command, chdir:, emscripten: false)
    prefix = emscripten ? "source #{Shellwords.escape(emsdk)}/emsdk_env.sh >/dev/null 2>&1 && " : ''
    puts "+ #{command}"
    status = system('bash', '-c', "set -euo pipefail; #{prefix}#{command}", chdir: chdir)
    abort "failed: #{command}" unless status
  end

  def emsdk
    File.expand_path(ENV.fetch('EMSDK', '~/emsdk'))
  end

  def capture(command, chdir:)
    output, status = Open3.capture2e('bash', '-c', "set -euo pipefail; #{command}", chdir: chdir)
    abort "failed: #{command}\n#{output}" unless status.success?
    output
  end

  def piper_phonemize(work)
    source = File.join(work, 'piper-phonemize')
    sh("git clone -q #{PIPER_PHONEMIZE_URL} piper-phonemize", chdir: work) unless Dir.exist?(source)
    sh("git checkout -q #{PIPER_PHONEMIZE_COMMIT}", chdir: source)
    source
  end

  def sources(source)
    %w[main phonemize phoneme_ids shared].map { |name| "#{source}/src/#{name}.cpp" }.join(' ')
  end

  # Native build of the same snapshot: the compiled espeak-ng-data and the native
  # reference the WebAssembly output is compared with.
  def host_build(work)
    sh("cmake -S #{ESPEAK} -B host -G Ninja #{ESPEAK_OPTIONS.join(' ')} -DESPEAK_USE_BUNDLED_SONIC=ON", chdir: work)
    sh('cmake --build host', chdir: work)
  end

  def native_reference(work)
    source = piper_phonemize(work)
    libs = %w[src/libespeak-ng/libespeak-ng.a src/ucd-tools/libucd.a src/speechPlayer/libspeechPlayer.a]
    sh("g++ -O1 -w -std=c++17 -I #{source}/src -I #{ESPEAK}/src/include #{sources(source)} " \
       "#{libs.map { |lib| "host/#{lib}" }.join(' ')} -lpthread -o native_phonemize", chdir: work)
    reference = JSON.parse(File.read(REFERENCE))
    reference['samples'].each do |sample|
      input = JSON.generate([{ text: sample.fetch('text') }])
      output = capture("./native_phonemize -l #{sample.fetch('voice')} --input #{Shellwords.escape(input)} " \
                       '--espeak_data host/espeak-ng-data', chdir: work)
      sample['phonemes'] = JSON.parse(output).fetch('phonemes').join
    end
    reference['espeak_ng_commit'] = ESPEAK_COMMIT
    File.write(REFERENCE, "#{JSON.pretty_generate(reference)}\n")
  end

  def wasm_build(work)
    source = piper_phonemize(work)
    sh("emcmake cmake -S #{ESPEAK} -B wasm -G Ninja #{ESPEAK_OPTIONS.join(' ')} -DUSE_KLATT=OFF " \
       "-DUSE_SPEECHPLAYER=OFF -DCOMPILE_INTONATIONS=OFF '-DCMAKE_C_FLAGS=#{WASM_C_FLAGS}'",
       chdir: work, emscripten: true)
    sh('cmake --build wasm --target espeak-ng', chdir: work, emscripten: true)
    FileUtils.mkdir_p(File.join(work, 'out'))
    sh("em++ -O3 -std=c++17 -w -I #{source}/src -I #{ESPEAK}/src/include #{sources(source)} " \
       "wasm/src/libespeak-ng/libespeak-ng.a wasm/src/ucd-tools/libucd.a #{LINK_OPTIONS.join(' ')} " \
       '--preload-file host/espeak-ng-data@/espeak-ng-data -o out/piper_phonemize.js',
       chdir: work, emscripten: true)
  end

  def publish(work)
    FileUtils.mkdir_p(PUBLISHED)
    ARTIFACTS.each { |name| FileUtils.cp(File.join(work, 'out', name), File.join(PUBLISHED, name)) }
    emcc = capture('source ' + Shellwords.escape(emsdk) + '/emsdk_env.sh >/dev/null 2>&1; emcc --version | head -1', chdir: work)
    manifest = {
      'description' => 'eSpeak NG compiled to WebAssembly with piper-phonemize (GPL-3.0-or-later)',
      'espeak_ng_commit' => ESPEAK_COMMIT,
      'espeak_ng_source' => 'native/vendor/espeak-rs-sys/espeak-ng (this repository; see UPSTREAM.md there)',
      'piper_phonemize' => { 'url' => PIPER_PHONEMIZE_URL.delete_suffix('.git'), 'commit' => PIPER_PHONEMIZE_COMMIT },
      'emscripten' => emcc.strip,
      'build_script' => 'scripts/build_web_phonemizer.rb',
      'sha256' => ARTIFACTS.to_h { |name| [name, Digest::SHA256.file(File.join(PUBLISHED, name)).hexdigest] }
    }
    File.write(File.join(PUBLISHED, 'MANIFEST.json'), "#{JSON.pretty_generate(manifest)}\n")
  end

  def main(argv)
    options = { work: nil, reference: false }
    OptionParser.new do |parser|
      parser.on('--work DIR', 'scratch build directory (default: a temporary one)') { |dir| options[:work] = File.expand_path(dir) }
      parser.on('--reference', 'only refresh native_reference.json') { options[:reference] = true }
    end.parse!(argv)
    work = options[:work] || Dir.mktmpdir('web-phonemizer')
    FileUtils.mkdir_p(work)
    host_build(work)
    native_reference(work)
    return if options[:reference]

    wasm_build(work)
    publish(work)
  end
end

require 'shellwords'
BuildWebPhonemizer.main(ARGV) if $PROGRAM_NAME == __FILE__
