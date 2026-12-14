// Composes the production conversion objects of this page: IndexedDB job
// store, repository, Rust session runtime, Piper module worker from the
// runtime tree, model verification and the conversion client. The synthesis
// can be replaced through `options.synthesis` (used only by the test page).

import { loadConverterRuntime, loadTtsCatalog, runtimeBaseUrl } from "runtime/converter_runtime"
import { PiperClient } from "runtime/piper_client"
import { pendingModelInstallation } from "runtime/model_installation"
import { ModelIntegrity } from "runtime/model_integrity"
import { createConversionRuntime, createPiperPreparation, createSynthesis } from "runtime/conversion_runtime"
import { IndexedDBJobStore } from "runtime/job_store"
import { JobRepository } from "runtime/job_repository"
import { JobExecution } from "runtime/job_execution"
import { ConversionClient } from "runtime/conversion_client"
import { audioSeals, storedAudioUse } from "runtime/audio_identity"
import { loadTtsPreferences, onlineFallbackAllowed } from "runtime/tts_preferences"
import { installedModel } from "runtime/model_installation"
import { installedModelIds, preferencesForBook, RESOLVER_PLATFORM } from "runtime/language_voice"

const PIPER_WORKER_PATH = "workers/piper_worker.js"

/** @param {any} source @param {any} audio */
async function seal(source, audio) {
  const bindings = await loadConverterRuntime()
  return audioSeals(source, audio, bindings.tts_request_cache_material_v2)
}

/** @param {any} saved @param {any} audio */
async function matches(saved, audio) {
  const bindings = await loadConverterRuntime()
  return storedAudioUse(saved, audio, bindings.tts_request_cache_material_v2)
}

/** The Rust language resolver, with the models installed in this browser. @param {any} preferences @param {string} [language] */
async function languageVoice(preferences, language) {
  const bindings = await loadConverterRuntime()
  const installedIds = await installedModelIds(await loadTtsCatalog(), installedModel)
  return preferencesForBook(preferences, language, { resolve: bindings.tts_resolve_language_model_json_v1, installedIds })
}

/** The voices of the book's other languages, from Rust's narration plan over the chapter texts. */
async function passageVoices(document, preferences) {
  const bindings = await loadConverterRuntime()
  if (typeof bindings.book_narration_plan_json_v1 !== "function") return preferences
  try {
    const installedIds = await installedModelIds(await loadTtsCatalog(), installedModel)
    const { languages: _languages, ...base } = preferences
    const plan = JSON.parse(bindings.book_narration_plan_json_v1(JSON.stringify({
      schema_version: 1,
      chapter_texts: document.chapters.map(chapter => chapter.text),
      declared: document.language,
      per_language_choices: preferences.languages ?? {},
      primary: base.primary?.model_id ? base.primary : undefined,
      allow_online_fallback: onlineFallbackAllowed(base),
      installed_model_ids: installedIds,
      platform: RESOLVER_PLATFORM,
    })))
    const voices = plan.language_voices ?? {}
    return Object.keys(voices).length ? { ...preferences, language_voices: voices } : preferences
  } catch { return preferences } // Without a plan the job reads everything with its main voice.
}

/** The Rust chapter range resolver from WASM, or null when running on a stub fixture. */
async function chapterRangeRule() {
  const bindings = await loadConverterRuntime()
  return typeof bindings.chapter_range_json_v1 === "function"
    ? (request) => JSON.parse(bindings.chapter_range_json_v1(JSON.stringify(request)))
    : null
}

/**
 * @param {{storage?: Storage, synthesis?: import("./conversion_runtime.js").Synthesizer, pendingInstallation?: (modelId: string) => Promise<void> | undefined}} [options]
 */
export function createConversionPlatform({ storage, synthesis, pendingInstallation = pendingModelInstallation } = {}) {
  const integrity = new ModelIntegrity()
  const piper = new PiperClient(() => new Worker(new URL(PIPER_WORKER_PATH, runtimeBaseUrl()), { type: "module" }))
  const runtime = createConversionRuntime({
    loadBindings: loadConverterRuntime,
    loadCatalog: loadTtsCatalog,
    synthesis: synthesis ?? createSynthesis({
      ...createPiperPreparation({ loadCatalog: loadTtsCatalog, verifyModel: (model) => integrity.verifyModel(model), pendingInstallation }),
      piper,
    }),
  })
  const repository = new JobRepository(new IndexedDBJobStore(), matches)
  const execution = new JobExecution({ runtime, repository, seal })
  const client = new ConversionClient({ runtime, repository, execution, loadPreferences: () => loadTtsPreferences(storage),
    languageVoice: languageVoice, passageVoices: passageVoices, chapterRangeRule: chapterRangeRule })
  return { client, integrity, repository }
}
