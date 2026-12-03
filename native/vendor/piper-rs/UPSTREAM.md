# Vendored Piper Rust runtime

Source: piper-rs 0.2.0 from the crates.io registry, upstream commit
`d70b0970a87453f3476b5fd6cf9edf329be8b445`.
Repository: https://github.com/thewh1teagle/piper-rs

Upstream Cargo package metadata declares the MIT license. The published crate
and upstream repository contain no separate license file; the declaration is
preserved in Cargo.toml.

Local change: pin `ort` to `=2.0.0-rc.11` (ONNX Runtime API 23), whose bindings
still support Intel macOS. Product macOS builds use the checksum-pinned
prebuilt ONNX Runtime 1.28.2 from the Sherpa maintainer's runtime releases,
whose Intel artifact declares macOS 10.15. This preserves the product's macOS
12 target without compiling ONNX. Actual inference must verify the API 23 /
runtime combination. iOS uses its separately built platform artifact.
The `ort` dependency keeps upstream's default features except `tls-native`,
which is replaced by `tls-rustls`: the build-time binary download must not
require system OpenSSL headers (the Debian server image has none).
Inference now accepts request cancellation through ONNX RunOptions termination.
A scoped monitor is joined after inference; no worker is detached. Cancellation
is checked before and after synchronous phonemization, which cannot itself be
interrupted through the current eSpeak API. The original create API delegates
to the cancellable implementation with an always-active request.
The patched `espeak-rs` dependency restores clause punctuation before this
crate joins phoneme sentences; see [phonemization](../../../docs/piper-phonemization.md).
All used Session,
Tensor construction and extraction APIs have matching rc.11 signatures.
`create_marked` also returns where later sentences start (`src/marks.rs`). The
VITS duration node `/Ceil_output_0` is listed as an extra graph output on an
in-memory copy of the model; the voice file and its hash are never changed, and a
voice without the node, or one ONNX Runtime refuses with it, loads unmodified.
Removed example manifest entries whose sample files are not vendored.

Native build and synthesis tests must establish runtime compatibility; source
comparison alone does not prove it. Android and iOS use their actual target
artifacts and the same API level, without pretending host libraries are portable.

The configuration decoder also accepts an omitted or null `speaker_id_map` for
single-speaker models, including the catalog's pinned Cadu and Jeff exports.
Multi-speaker models still require a map; malformed present maps are rejected.
The extracted decoder is shared with model-free Rust workspace regression tests
so these configurations are checked before ONNX session initialization. Named
speaker IDs and synthesis parameters are preserved.

Piper 1.5 voice configs (`piper_version` 1.5.0) list multi-codepoint phonemes
such as `aɪ` in `phoneme_id_map` and name them in `vowel_clusters`. The decoder
keeps them in `multi_phoneme_id_map`, and `phoneme_tokens` merges adjacent
codepoints that form a cluster before lookup, longest match first, as
`libpiper` and Python Piper 1.5 do (OHF-Voice/piper1-gpl `libpiper/src/piper.cpp`).
Voices without `vowel_clusters` keep per-codepoint lookup unchanged. Sentence
marks take the same tokens, so durations stay aligned with the input ids.

Local change: `create_marked` splits the phoneme sequence after punctuation phonemes
(`src/pauses.rs`, like the `phoneme_silence` of Piper's C++ runtime), synthesizes each piece
and inserts digital silence between them: 150 ms after `, ; :` and 300 ms after `. ! ? …`
that has more speech after it, never after the final piece. The punctuation phonemes stay in
the stream, so the model keeps its question/exclamation intonation. Silence lengths are whole
model frames, and sentence marks count the inserted silence as its own duration entry.
`Piper::with_punctuation_pauses` overrides the defaults.
