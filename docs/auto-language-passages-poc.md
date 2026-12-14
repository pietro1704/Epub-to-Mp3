# POC: automatic language of passages (2026-12-12)

Question: can any passage, in any language pair, be read with the voice of its own language?

Finding: the pipeline already does it per sentence. `language::passages` runs `whatlang` on each
sentence (minimum 24 letters in Latin script, 4 in others, reliable results only) and the worker
splits segments at every language change (`worker/language_routing.rs`). Measured with
`crates/converter-core/tests/poc_auto_language_passages.rs` (synthetic text, `-- --nocapture`):

- 11 of 14 expectations hold across pt/en/es/de/fr pairs: whole foreign sentences switch, short
  phrases ("Good morning") and names ("Nova York", "San Francisco") do not switch falsely.
- Gap 1: a quotation inside one sentence ("Ele disse que "the quick brown fox ..." era ...") is
  not split out; the unit is the sentence.
- Gap 2 (fixed in conversion, 2026-12-13): a short sentence after a foreign one no longer inherits the
  paragraph's detection; with a known book language it keeps that language ("Then he left." stays English).
- Cost: 5,000 words (800 passages) take 2.6 s in an unoptimized test build, single thread.
  Release timing was not measured.

Not done (needs Pietro's decision before any product change): split quoted and parenthetical
spans as their own passages, and stop the paragraph fallback from overriding a short sentence
whose neighbours disagree. Both would be flag-gated in `language::passages`.

## Wired into conversion (2026-12-13)

- Markup first: `lang`/`xml:lang` on any element below `<body>` is a language span of the chapter
  (`Chapter.language_spans`, mapped onto the spoken layer when footnotes are narrated). It outranks
  detection and loses only to an explicit request language or a passage correction.
- Detection second: a monolingual book's main language is now a default, not a command, so a
  confidently detected foreign sentence is read with that language's voice (streaming and export,
  every client: the routing is in `converter-core`). Without an installed voice the passage keeps
  the book's voice, as before.
- Cache identity: only chapters that hold a foreign passage get a new key; all other audio is kept.
- Not done: quotations inside one sentence (gap 1) stay with the sentence's language unless the
  markup tags them.
