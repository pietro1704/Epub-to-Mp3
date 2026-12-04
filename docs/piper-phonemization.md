# Piper punctuation and sentence boundaries

Piper consumes punctuation as phoneme tokens. eSpeak's ordinary
`espeak_TextToPhonemes` returns IPA without those tokens; clause punctuation is
separate metadata. Searching the IPA string for punctuation silently loses
sentence boundaries and joins neighboring clause words.

The embedded wrapper uses a small terminator-aware C bridge and restores
period, question mark, exclamation mark, comma, colon and semicolon using the
same mapping as [upstream Piper phonemization](https://github.com/rhasspy/piper-phonemize/blob/master/src/phonemize.cpp).
Subclauses include a separating space. Sentence metadata closes each output
sentence; punctuation is not guessed by splitting the source text. Decimal
commas, language-specific parsing and UTF-8 remain eSpeak's responsibility.
EOF and paragraph terminators close a sentence without inventing a period.
Piper joins these sentence outputs before inference, preserving punctuation.

The Rust wrapper serializes voice selection, clause decoding and copying the
global C buffer so concurrent callers retain their requested voice and text.
Translation failures return an error instead of retrying a non-advancing clause.
This does not change providers, model artifacts, noise/length scales or chunk
size. Faber remains the default. It does not establish that another model is
necessary or that 800 characters is an optimal Piper input size.

Run `mise run piper:phonemes:test` for the model-free runtime regressions.
The crate is an explicit workspace member, so the required Rust CI workspace
test step executes them. Tests exercise real eSpeak with Portuguese sentences,
subclauses, accents, decimal commas, EOF, invalid requests and concurrent voices.
English separators, language-marker removal and Arabic output remain covered;
Arabic assertions avoid depending on a specific installed dictionary revision.
The eSpeak build provides phoneme data on the host; CI supplies packaged data
through `PIPER_ESPEAKNG_DATA_DIRECTORY`.

Existing generated audio is preserved; this correction applies to new synthesis.
These tests establish punctuation reaching Piper's input, not audible quality.
Acceptance still requires listening to the same Portuguese prose/dialogue on
the native app, checking pauses, expression and chunk continuity. Device and
audible acceptance are deferred to the final iPhone validation campaign.

## Silence after punctuation

Piper's own prosody leaves little audible pause at punctuation. `piper-rs` therefore
splits the phoneme sequence after real punctuation phonemes (the ones restored above),
synthesizes each piece and inserts digital silence: 150 ms after `, ; :` and 300 ms
after `. ! ? …` that has more speech after it, never after the final piece. The
punctuation phonemes stay in the stream, so question and exclamation intonation is
kept. eSpeak's own clause limits and wrapped source lines emit no punctuation token, so
long unpunctuated text is one unbroken inference. Sentence marks (`pmrk`) include the
inserted silence. The policy is part of the Piper segment cache identity
(`piper-punctuation-pauses-v1` in `crates/converter-core/src/worker/heading_pauses.rs`).

## Text eSpeak would spell out

Before phonemizing, `espeak-rs` blanks ornament glyphs (dingbats, geometric shapes, emoji)
and lines made only of rule or asterisk characters, and writes pt-BR clock times such as
`10h30` as `10 horas e 30`. eSpeak otherwise spells a divider glyph by glyph ("símbolo
dois sete dois quatro", "asterisco") and reads the `h` of a clock time as a letter. Only
the phonemizer input changes; reader text and sentence marks keep the original characters.

## Browser phonemizer

The web client phonemizes with eSpeak NG compiled to WebAssembly together with
piper-phonemize, so it cannot run the `espeak-rs` clause loop. `piper_phonemizer_text_v1`
(`crates/converter-wasm/src/piper_text.rs`) rewrites the text before the phonemizer reads it,
with the same sources as native: `speech_text.rs` (ornaments, dividers, clock times) and
`abbreviation.rs`. A title such as "Dr." before a name loses its full stop (a Portuguese
"Art.", "Pág.", "Núm." or "Sto." keeps it, followed by a no-break space, because the stop
selects the abbreviation entry), so the wasm phonemizer reports no sentence end after
"doutor". Only the phonemizer input changes; the sentence marks match the original text.

## Leading space before the first phoneme

Faber 1.5 swallows the onset of a short unstressed word that opens an utterance or a piece
after a comma: "na sua cinta" was heard as "a sua cinta", "no seu" as "o seu", "da sua" as
"a sua", although the phonemes and ids were correct. `piper-rs` therefore puts one space id
between BOS and the first phoneme of every inference piece (a piece that already opens with a
space keeps just one; two spaces make the voice add a syllable). Checked by transcribing the
renders with whisper.cpp `ggml-small`. The web runtime builds its own ids; `piper_lead_space_ids_json_v1` (converter-wasm) puts the same space first in each sentence it phonemized.
