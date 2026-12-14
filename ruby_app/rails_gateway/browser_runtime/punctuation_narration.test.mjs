import assert from "node:assert/strict"
import test from "node:test"
import * as preferences from "../app/javascript/runtime/tts_preferences.js"
import { preferencesForBook } from "../app/javascript/runtime/language_voice.js"
import { ConversionClient } from "../app/javascript/runtime/conversion_client.js"
import { createConversionRuntime } from "../app/javascript/runtime/conversion_runtime.js"

function memoryStorage() {
  const values = new Map()
  return { getItem: key => values.get(key) ?? null, setItem: (key, value) => values.set(key, value) }
}

test("an EPUB using a conversion-specific voice keeps both saved punctuation choices", async () => {
  const storage = memoryStorage()
  const base = preferences.loadTtsPreferences(storage)
  preferences.saveTtsPreferences(storage, { ...base, punctuation_narration: { quotes: false, parentheses: false } })
  const book = await preferencesForBook(preferences.loadTtsPreferences(storage), "en-US", {
    resolve: () => JSON.stringify({ status: "selected", selection: { ...preferences.faber, model_id: "en_US-lessac-medium" } }),
  })
  const job = preferences.effectiveTtsPreferences(book, { ...preferences.faber, model_id: "en_US-amy-medium" })
  assert.equal(job.primary.model_id, "en_US-amy-medium")
  assert.deepEqual(job.punctuation_narration, { quotes: false, parentheses: false })
})

test("quotation marks and parentheses default to on and change independently across reloads", () => {
  const storage = memoryStorage()
  const base = preferences.loadTtsPreferences(storage)
  assert.equal(preferences.narratesPunctuation(base, "quotes"), true)
  assert.equal(preferences.narratesPunctuation(base, "parentheses"), true)
  assert.equal("punctuation_narration" in base, false)

  preferences.saveTtsPreferences(storage, preferences.withPunctuationNarration(base, "quotes", false))
  const quotesOff = preferences.loadTtsPreferences(storage)
  assert.deepEqual(quotesOff.punctuation_narration, { quotes: false })
  assert.equal(preferences.narratesPunctuation(quotesOff, "parentheses"), true)

  const bothOff = preferences.withPunctuationNarration(quotesOff, "parentheses", false)
  const parenthesesOff = preferences.withPunctuationNarration(bothOff, "quotes", true)
  assert.deepEqual(parenthesesOff.punctuation_narration, { parentheses: false })
  assert.equal("punctuation_narration" in preferences.withPunctuationNarration(parenthesesOff, "parentheses", true), false)
})

const source = "Dijo «sí» (en voz baja)."
function failedJobClient(loadBindings) {
  const runtime = createConversionRuntime({ loadBindings })
  const job = {
    snapshot: { state: "failed", errorCategory: "tts_provider" },
    language: "es",
    preferences: { primary: preferences.faber, secondary: preferences.system, punctuation_narration: { quotes: false } },
    document: { chapters: [{ text: source }] },
  }
  return new ConversionClient({ runtime, repository: {
    ensureRestored: async () => {},
    get: () => job,
  } })
}

test("native fallback prepares a spoken copy with the failed job's language and punctuation settings", async () => {
  const spoken = "Dijo «sí» abre paréntesis en voz baja cierra paréntesis."
  const requests = []
  const client = failedJobClient(async () => ({
    narration_text_json_v1(json) {
      requests.push(JSON.parse(json))
      return JSON.stringify(spoken)
    },
  }))
  const policy = await client.getNativePlaybackPolicy("fixture")
  assert.equal(policy.speechText(source), spoken)
  assert.deepEqual(requests, [{ text: source, language: "es", punctuationNarration: { quotes: false } }])
  assert.equal((await client.getJobFullText("fixture")).chapters[0].text, source)
})

test("native fallback remains available when the loaded bindings predate punctuation narration", async () => {
  const client = failedJobClient(async () => ({}))
  assert.deepEqual(await client.getNativePlaybackPolicy("fixture"), { language: "es", voice: null })
})

test("changing quotes or parentheses keeps a saved dashes and colons choice", () => {
  const base = { ...preferences.loadTtsPreferences(memoryStorage()), punctuation_narration: { dashes: true, colons: true } }
  const quotesOff = preferences.withPunctuationNarration(base, "quotes", false)
  assert.deepEqual(quotesOff.punctuation_narration, { quotes: false, dashes: true, colons: true })
  const quotesBack = preferences.withPunctuationNarration(quotesOff, "quotes", true)
  assert.deepEqual(quotesBack.punctuation_narration, { dashes: true, colons: true })
})
