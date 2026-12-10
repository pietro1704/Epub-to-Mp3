import { preferencesForBook } from "../app/javascript/runtime/language_voice.js"
import assert from "node:assert/strict"
import test from "node:test"
import {
  FOOTNOTE_NARRATIONS, effectiveTtsPreferences, footnoteNarration, loadTtsPreferences,
  saveTtsPreferences, withFootnoteNarration,
} from "../app/javascript/runtime/tts_preferences.js"

// WEB-SETTINGS-FOOTNOTE-NARRATION (iPhone settings.footnoteNarration): notes are read inline by default;
// turning it off skips them, and that choice reaches every conversion (also per-job overrides).
const memory = () => { const data = {}; return { getItem: key => data[key] ?? null, setItem: (key, value) => { data[key] = value } } }
const base = loadTtsPreferences(memory())

test("the choices match the converter", () => assert.deepEqual(FOOTNOTE_NARRATIONS, [ "inline", "skip" ]))

test("notes are read inline by default", () => assert.equal(footnoteNarration(base), "inline"))

test("skip is saved with the preferences and survives a reload", () => {
  const storage = memory()
  saveTtsPreferences(storage, withFootnoteNarration(base, "skip"))
  assert.equal(footnoteNarration(loadTtsPreferences(storage)), "skip")
})

test("inline is the default and is not written out", () => {
  assert.equal("footnote_narration" in withFootnoteNarration(withFootnoteNarration(base, "skip"), "inline"), false)
})

test("an unknown value is ignored", () => assert.equal(footnoteNarration(withFootnoteNarration(base, "loud")), "inline"))

test("a per-job voice override keeps skipping notes", () => {
  const saved = withFootnoteNarration(base, "skip")
  const used = effectiveTtsPreferences(saved, { engine: "system", model_id: null, voice: null })
  assert.equal(footnoteNarration(used), "skip")
})

test("a language default keeps skipping notes", async () => {
  const saved = { ...withFootnoteNarration(base, "skip"), languages: { pt: { engine: "piper", model_id: "pt_BR-faber-medium", voice: null } } }
  assert.equal(footnoteNarration(await preferencesForBook(saved, "pt-BR", { resolve: () => JSON.stringify({ status: "selected", selection: saved.languages.pt }) })), "skip")
})
