import test from "node:test"
import assert from "node:assert/strict"
import * as models from "../app/javascript/runtime/models_by_language.js"
import { languageOrder, modelSections, relevantSections } from "../app/javascript/runtime/models_by_language.js"
import { faber, loadTtsPreferences, preferencesForLanguage, withLanguageChoice } from "../app/javascript/runtime/tts_preferences.js"

const model = (id, language, quality = "medium", extra = {}) => ({
  id, engine: "piper", revision: "r", runtime_available: true, artifacts: [ { bytes: 10 }, { bytes: 5 } ],
  languages: [ language ], metadata: { presentation: { model_name: id, quality } }, ...extra,
})
const catalog = {
  providers: [ { provider: "piper", runtime: "piper", targets: [ "web" ], capabilities: { audio_bytes: true, online: false } } ],
  models: [
    model("en-medium", "en"), model("en-high", "en", "high"), model("en-low", "en", "low"),
    model("pt_BR-faber-medium", "pt"), model("ru-voice", "ru", "medium", { hidden: true }),
    model("piper-default", "en"),
  ],
}
const make = options => modelSections({
  catalog, languages: [ "en", "pt", "ru" ], installed: new Set(), choices: {}, systemLanguages: new Set([ "ru" ]),
  allowOnlineFallback: false, ...options,
})
const rows = (sections, language) => sections.find(section => section.language === language).rows.map(row => row.id)

test("one section per language; local first, ready first, then quality", () => {
  const sections = make({ installed: new Set([ "pt_BR-faber-medium" ]) })
  assert.deepEqual(sections.map(section => section.language), [ "pt", "en", "ru" ])
  assert.deepEqual(rows(sections, "en"), [ "piper:en-high", "piper:en-medium", "edge:en" ])
  assert.equal(sections[0].rows[0].availability, "ready")
  assert.equal(sections[1].rows[0].availability, "downloadable")
  assert.equal(sections[1].rows[0].bytes, 15)
})

test("hidden voices are left out unless installed and the system voice stays", () => {
  assert.deepEqual(rows(make(), "ru"), [ "system:ru", "edge:ru" ])
  assert.ok(rows(make({ installed: new Set([ "ru-voice" ]) }), "ru").includes("piper:ru-voice"))
})

test("system and Edge cannot be chosen for conversion in the browser", () => {
  const ru = make().find(section => section.language === "ru")
  assert.deepEqual(ru.rows.map(row => row.availability), [ "listeningOnly", "unavailable" ])
})

test("Low voices appear only when chosen; there is no option to reveal them", () => {
  assert.ok(!rows(make({ showLowQuality: true }), "en").includes("piper:en-low"))
  const chosen = make({ choices: { en: { engine: "piper", model_id: "en-low" } } })
  assert.ok(rows(chosen, "en").includes("piper:en-low"))
})

test("the section lists the book's, chosen and downloaded languages, else the browser's", () => {
  const ids = (sections, focus) => relevantSections(sections, focus, [ "ru-RU", "en-US" ]).map(section => section.language)
  assert.deepEqual(ids(make(), null), [ "ru" ])
  assert.deepEqual(ids(make({ installed: new Set([ "pt_BR-faber-medium" ]) }), "en-GB"), [ "pt", "en" ])
})

test("languages follow the browser's, then popularity, then the tag", () => {
  const catalogLanguages = [ { tag: "ca" }, { tag: "en", popularity_rank: 1 }, { tag: "pt", popularity_rank: 3 }, { tag: "ab" } ]
  assert.deepEqual(languageOrder(catalogLanguages, [ "pt-BR" ]), [ "pt", "en", "ab", "ca" ])
})

test("a language default applies only to books of that language", () => {
  const voice = { engine: "piper", model_id: "en-high", voice: null }
  const saved = withLanguageChoice(loadTtsPreferences(undefined), "en-US", voice)
  assert.deepEqual(preferencesForLanguage(saved, "en-GB").primary, voice)
  assert.deepEqual(preferencesForLanguage(saved, "pt-BR").primary, { ...faber })
  assert.equal("languages" in preferencesForLanguage(saved, "en"), false)
  assert.equal("languages" in preferencesForLanguage(saved, undefined), false)
})

test("the section opens at the book's language, as the iPhone does", () => {
  const sections = make({ installed: new Set([ "pt_BR-faber-medium" ]) })
  assert.deepEqual(models.focusFirst(sections, "en-US").map(section => section.language), [ "en", "pt", "ru" ])
  assert.deepEqual(models.focusFirst(sections, null).map(section => section.language), [ "pt", "en", "ru" ])
})

test("the book's language is the picker's choice, else the first ready book's", () => {
  const books = [ { status: "error" }, { status: "ready", document: { language: "en-US" } } ]
  assert.equal(models.bookFocus(books, "auto"), "en-US")
  assert.equal(models.bookFocus(books, "pt"), "pt")
  assert.equal(models.bookFocus([], "auto"), null)
})

test("only a downloaded voice that no default uses can be removed", () => {
  const rows = make({ installed: new Set([ "en-high" ]) }).find(section => section.language === "en").rows
  assert.deepEqual(rows.filter(models.canRemove).map(row => row.id), [ "piper:en-high" ])
  const voice = { engine: "piper", model_id: "en-high", voice: null }
  const base = loadTtsPreferences(undefined)
  assert.equal(models.isConfigured(base, "en-high"), false)
  assert.equal(models.isConfigured(base, faber.model_id), true)
  assert.equal(models.isConfigured({ ...base, secondary: voice }, "en-high"), true)
  assert.equal(models.isConfigured(withLanguageChoice(base, "en", voice), "en-high"), true)
})
