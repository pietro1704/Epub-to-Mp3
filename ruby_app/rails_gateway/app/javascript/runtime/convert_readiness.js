// Whether the voices captured for the queued books can produce MP3 now, so
// that Convert is never offered for a job that would fail on a missing model.

/**
 * @typedef {import("./tts_preferences.js").TtsPreferences} TtsPreferences
 * @typedef {import("./converter_runtime.js").TtsCatalogModel} TtsCatalogModel
 * @param {TtsPreferences[]} books the preferences of each job
 * @param {{catalog: {models: TtsCatalogModel[]}, installed: (model: TtsCatalogModel) => Promise<boolean>, pendingInstallation: (modelId: string) => Promise<void> | undefined}} io
 * @returns {Promise<{state: "ready"} | {state: "preparing" | "missing", modelId: string}>}
 */
export async function convertReadiness(books, { catalog, installed, pendingInstallation }) {
  for (const { primary, secondary } of books) {
    // Voices without a local model are accepted or refused by the converter.
    if (primary.engine !== "piper" || !primary.model_id) continue
    let usable = false
    for (const selection of [ primary, secondary ]) {
      if (selection?.engine !== "piper") continue
      const model = catalog.models.find(candidate => candidate.id === selection.model_id)
      if (model && !pendingInstallation(model.id) && await installed(model)) { usable = true; break }
    }
    if (!usable) return { state: pendingInstallation(primary.model_id) ? "preparing" : "missing", modelId: primary.model_id }
  }
  return { state: "ready" }
}
