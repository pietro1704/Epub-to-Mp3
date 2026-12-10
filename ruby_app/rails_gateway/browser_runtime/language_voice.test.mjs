import assert from "node:assert/strict"
import test from "node:test"
import { preferencesForBook } from "../app/javascript/runtime/language_voice.js"
import * as preferencesModule from "../app/javascript/runtime/tts_preferences.js"
import { faber, loadTtsPreferences, system, withLanguageChoice } from "../app/javascript/runtime/tts_preferences.js"

const english = { engine: "piper", model_id: "en_US-lessac-medium", voice: null }
const resolver = (resolution, requests = []) => request => { requests.push(JSON.parse(request)); return JSON.stringify(resolution) }

test("the book language, the saved choices and what is installed go to the Rust resolver", async () => {
  const requests = []
  const saved = withLanguageChoice(loadTtsPreferences(undefined), "en-US", english)
  await preferencesForBook(saved, "en-GB", {
    resolve: resolver({ status: "selected", selection: english }, requests),
    installedIds: [ english.model_id ], systemVoices: [ "en-US" ],
  })
  assert.deepEqual(requests, [ {
    schema_version: 1, book_language: "en-GB", per_language_choices: { en: english }, primary: { ...faber },
    allow_online_fallback: false, allow_automatic_system_voice_fallback: true,
    installed_model_ids: [ english.model_id ], system_voices: [ "en-US" ], platform: "Linux",
  } ])
})

test("the selection Rust returns becomes the primary voice; the reserve stays unless it is the same voice", async () => {
  const saved = withLanguageChoice(loadTtsPreferences(undefined), "en", english)
  const book = await preferencesForBook(saved, "en", { resolve: resolver({ status: "selected", selection: english }), installedIds: [ english.model_id ] })
  assert.deepEqual(book.primary, english)
  assert.deepEqual(book.secondary, { ...system })
  assert.equal("languages" in book, false)
  const reserve = { ...saved, secondary: english }
  assert.equal((await preferencesForBook(reserve, "en", { resolve: resolver({ status: "selected", selection: english }), installedIds: [] })).secondary, null)
})

test("without a usable local voice the saved preferences stand and the job reports its own reason", async () => {
  const saved = withLanguageChoice(loadTtsPreferences(undefined), "en", english)
  for (const status of [ "missing_model", "system_fallback" ]) {
    const book = await preferencesForBook(saved, "en", { resolve: resolver({ status, selection: status === "missing_model" ? undefined : { ...system } }), installedIds: [] })
    assert.deepEqual(book.primary, { ...faber })
    assert.equal("languages" in book, false)
  }
})

test("a book without a language never reaches the resolver", async () => {
  const requests = []
  const saved = withLanguageChoice(loadTtsPreferences(undefined), "en", english)
  const book = await preferencesForBook(saved, undefined, { resolve: resolver({}, requests), installedIds: [] })
  assert.deepEqual(requests, [])
  assert.deepEqual(book.primary, { ...faber })
})

test("the web keeps no per-language voice logic of its own", () => {
  assert.equal("preferencesForLanguage" in preferencesModule, false)
})
