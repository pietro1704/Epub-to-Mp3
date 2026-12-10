# WIP: web rewind-on-resume and voice per language (card WEB-REWIND-AND-VOICE-PER-LANGUAGE-20261210)

Branch: feat/web-rewind-voice-per-language (no PR yet). Red commit: 8480e6f59.

## Done (ruby_app/rails_gateway)
- Rewind: the rule already lives in Rust (resume_rewind.rs) and WASM exports playback_resume_rewind_json_v1. No Rust change needed.
  StreamPlayer gets resumeRule/now options and paused()/resumed(); player_controller wires the WASM call; _player.html.erb binds pause/play events.
- Voice: new runtime/language_voice.js (preferencesForBook, installedModelIds) calls WASM tts_resolve_language_model_json_v1 (platform "Linux").
  ConversionClient takes a languageVoice dependency (wired in conversion_platform.js); narration_policy_controller.capture is now async;
  book_picker_controller.start is async (captureItems/enqueue). preferencesForLanguage removed from tts_preferences.js.
- Tests: resume_rewind.test.mjs, language_voice.test.mjs, conversion_jobs.test.mjs (new case); footnote/models_by_language tests adapted.

## Not verified
- The final node test run (after the try/catch added to language_voice.js) was started and not confirmed. Earlier full run: only 4 env failures (missing browser_runtime/node_modules, phonemizer parity).
- Ruby system tests (narration_policy_test.rb etc.), real browser check, wasm build.

## Next
1. Run: mise exec -- node --test --test-concurrency=2 --import ./browser_runtime/importmap_resolver.mjs browser_runtime/{resume_rewind,language_voice,conversion_jobs,footnote_narration,models_by_language,stream_player}.test.mjs
2. Check Ruby system tests touching narration policy / start flow; rails:web:test.
3. Open ready PR, gh pr merge --auto --squash, watch CI, remove worktree.
4. Browser check for Pietro: pause 6+ min then resume steps back ~10 s; a book in a language with a per-language voice converts with it.
