# Apple converter-ffi boundary

`ConverterFFIAdapter` loads the bundled Rust dylib and calls the C ABI for
metadata, conversion and model capabilities. `RustConversionCoordinator` owns
client orchestration; the shared Rust core owns conversion and artifacts.
There is no HTTP/Python fallback. Dylibs and XCFrameworks are not checked in.

## Hosted device-app validation archive

When local Interface Builder compilation requires an unavailable iOS platform,
dispatch `converter-ffi-ios-prebuilt.yml` with `build_app_only=true` on the
reviewed source branch. This separate mode builds an unsigned Debug device archive
on the hosted Xcode 16.4 toolchain. It does not use signing secrets, publish a
release, upload to TestFlight, install models or launch any device/Simulator.
Normal runtime production remains master-only and is skipped in this mode.

The `ios-device-validation-app-v1` artifact contains a zipped `.xcarchive` and a
receipt recording its SHA-256, exact checkout, source inputs, workflow run and
toolchain. Packaging rejects source changes during the build and checks the
device architecture/platform, minimum OS, embedded Piper ABI and phonemizer data.
Before local signing, authenticate the producer run/head and recheck the receipt
with `scripts/package_ios_validation_archive.rb verify ROOT PACKAGE` against that
exact checkout. An archive is build evidence; signing, installation and actual
iPhone playback/reader acceptance remain separate steps. Never install an
unsigned bundle or describe this validation archive as a release.

Build and verify physical-iOS artifacts through `converter-ffi:ios-device` and
`converter-ffi:ios-device:verify`. Device runs use `docs/device-benchmark.md`;
`apple:foundation:ffi:test` tests the real host Rust dylib with native XCTest.

## Playback chunk anchor

`converter_chunk_anchor_json_v1(const uint8_t *tag, size_t len)` takes the whole leading ID3 tag of a
streamed playback chunk and returns an owned string (free with `converter_string_free`) or null, with
no stored error, when there is no valid anchor:
`{"version":1,"sourceOffset":42,"sourceLength":17}`. Both values count Unicode scalars of the chapter
text: where the chunk starts and how much it speaks. The chunk's duration is its own audio duration;
the audio callback and chunk events are unchanged. The anchor is a private `PRIV` frame (owner
`epubtomp3.chunk-anchor`), separate from the word-timing frame, which decoders and players skip.
Every narrated segment carries it, streamed or written to the chapter file; a finished chapter file
has a narration timeline instead (below) and a book export has neither. A narrated footnote has the
range of the text spoken before it plus `"note":{"number":"1","sourceStart":90,"sourceEnd":120}`:
clients hold the end of that range while the note is read. Clients without measured words estimate
inside the chunk, restarting at each one. An anchor never identifies a spoken word.

Additive in version 1, the same frame may carry sentence marks:
`"marks":[{"sourceOffset":55,"audioStart":2.31}]`. Each entry is where a sentence after the chunk's
first one starts: the Unicode scalar offset in the chapter text, inside the chunk, and the seconds
into this chunk's decoded stream (encoder delay, trimmed silence and joined passages included). Both
values ascend strictly. The chunk start itself is implicit. The field is omitted when there is
nothing to say, and the reader drops an invalid list while keeping the anchor. Marks are predicted
from the voice's phoneme durations, so a sentence may be missing: clients estimate between the known
points. Piper voices without the duration node, other engines and audio cached before this field have
no marks. They are sentence starts, not word timings.

## Narration timeline

`converter_narration_timeline_json_v1(const uint8_t *tag, size_t len)` takes the whole leading ID3 tag
of a finished chapter file and returns an owned string (free with `converter_string_free`) or null,
with no stored error, when the tag says nothing about what the audio speaks:
`{"version":1,"spans":[{"audioStart":0.0,"duration":3.24,"sourceOffset":42,"sourceLength":17}]}`.
Each span is one narrated segment, in playback order: the seconds from the start of the file where
it begins, how long it lasts (the pause after the speech included; absent means to the end of the
file) and the Unicode scalar range of the chapter text it speaks. Spans never overlap; audio outside
every span has no known text. A span may carry the anchor's `marks`, with seconds counted from the
span start, and the anchor's `note` for a narrated footnote. The times are measured from the audio
frames of the file, so the timeline holds after any seek and for a file that starts in the middle of
the chapter. It is a private `PRIV` frame (owner `epubtomp3.narration-timeline`) written when the
segments are joined; a file made of a single segment keeps its chunk anchor and reads as one span
without a duration. Clients estimate only inside a span and never across spans. Chapter audio cached
before this frame existed is made again.

## Explicit options

Existing conversion symbols retain their signatures and Edge defaults. Explicit
options require both `converter_conversion_options_validate_json_v1` (C bool)
and `converter_session_convert_job_options_json_v1` (owned C string result).
The latter takes session, output path, job ID, options JSON, inclusive start/end,
progress callback, chapter callback and context, in that order.

Example: `{"schema_version":1,"engine":"edge","voice":"pt-BR-FranciscaNeural","language":"pt-BR"}`.
Schema is required, unknown fields fail, and voice/language remain literal.
`clear_cache` refreshes only selected derived chapter text. `force_reprocess`
regenerates only selected audio through validated same-volume staging, preserving
prior audio on failure. Both flags default to false. Synthesis speed has no flag:
Rust always applies its one full-performance profile.
Explicit Piper requires `models_root` (absolute), `model_id` (one namespace
component), and relative `model_path`/`model_config_path` within that installed
namespace. Rust rejects traversal, missing files and symlink escapes, then checks
actual runtime initialization/readiness before book/output work. Edge/auto reject
model fields. Model paths are request-local, not process environment overrides;
initialization and synthesis share a transaction lock. A missing linked runtime
fails clearly; this interface does not install models or enable optional engines.

Rust validation precedes book/output access. Missing symbols never cause explicit
options to fall back to an unconfigured ABI. Only `(-1,-1)` means whole book;
nonnegative start / `-1` end means through the actual last chapter. Invalid
sentinels and ranges fail closed.

## Ownership and callbacks

Sessions and returned strings use their matching free functions. Callback JSON
is borrowed only during the callback; Swift copies it into `Data`. Its callback
box lives for the entire C call. The Rust shutdown gate drains running callbacks
and disables late worker clones before returning, protecting borrowed context
after timeout. Do not reenter the same gate or wait for ABI return in a callback.
This is a foreign-context lifetime guarantee, not full worker cancellation.

Host tests do not establish physical packaging, full conversion, model readiness,
frontend routing or playback behavior.

## Apple build destinations

For conversion performance measurements, build the Simulator Rust artifact with
`CONVERTER_FFI_BUILD_PROFILE=release mise run converter-ffi:ios-simulator`, then
set `CONVERTER_FFI_SIMULATOR_PROFILE=release` during the Debug app build. This
explicit option keeps Swift debugging available without unoptimized audio decoding.
Debug remains the default; invalid profiles fail before copying. Both variants
retain the same audio-integrity validation. Record the profile with every benchmark;
artifact correctness tests do not establish a performance gain.

Rust remains bundled in `EpubToMp3.app/Frameworks/libconverter_ffi.dylib` and runs
in the Swift app process. A separate compiler artifact is not a separate product.
Physical iOS uses `aarch64-apple-ios/release`; Simulator uses the host architecture
(`x86_64-apple-ios` or `aarch64-apple-ios-sim`), Debug or Release matching Xcode.
The packaging phase validates Mach-O architecture, Apple platform and ABI before
copying/signing. macOS keeps its existing separate native artifact route.

`mise run converter-ffi:ios-simulator` builds Debug with one job under the shared
lease, refusing a booted Simulator. `mise run converter-ffi:ios-packaging:test`
exercises real artifact rejection and isolated signed bundling, without launching
Simulator. These do not prove app startup or native UI behavior.

Use Xcode 26.3 for local Apple development, builds and tests through the guarded
project tasks and their explicit
`DEVELOPER_DIR=/Applications/Xcode-26.3.0.app/Contents/Developer`. The hosted
workflows keep Xcode 16.4 for the prebuilt packages and their receipts. Do not
change the global Command Line Tools selection.

Intel Simulator execution is quarantined. Do not launch a Simulator, reuse an
old artifact to bypass the gate, or follow earlier smoke-test instructions.
Simulator artifact compilation does not authorize runtime execution. Required
SE1/iOS 15.5 reader acceptance remains pending until separately reauthorized;
a physical device or another runtime does not replace that requirement.

See [execution policy](../../../docs/agents/execution-policy.md) for toolchain,
platform ownership, guarded compilation and current safety boundaries. Historical
smoke-test results do not establish current runtime acceptance.
