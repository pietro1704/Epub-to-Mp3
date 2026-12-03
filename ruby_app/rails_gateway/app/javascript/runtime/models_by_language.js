// The web Models section. Mirrors the iPhone's ModelsByLanguageViewState and
// ModelsRelevantLanguages: one section per book language, local voices before online ones.
import { browserSelections } from "runtime/tts_catalog"
import { edge, languageKey, system } from "runtime/tts_preferences"

const AVAILABILITY = { ready: 0, downloadable: 1, listeningOnly: 1, unavailable: 1 }
const QUALITY = { high: 0, medium: 1, low: 2 }

/** Browser languages first, then popularity, then the tag. */
export function languageOrder(catalogLanguages, preferred) {
  const system = preferred.map(languageKey)
  const rank = ({ tag, popularity_rank }) => {
    const index = system.indexOf(tag)
    return index >= 0 ? index : system.length + (popularity_rank ?? 1000)
  }
  return [ ...catalogLanguages ].sort((a, b) => rank(a) - rank(b) || a.tag.localeCompare(b.tag)).map(({ tag }) => tag)
}

export function modelSections({ catalog, languages, installed, choices, systemLanguages }) {
  const selections = new Map(browserSelections(catalog).map(selection => [ selection.model_id, selection ]))
  const sections = languages.map(language => {
    const chosen = choices[language]
    const rows = catalog.models
      .filter(model => model.id !== "piper-default" && model.engine !== "system" && model.engine !== "edge")
      .filter(model => model.languages?.some(value => languageKey(value) === language))
      .filter(model => !model.hidden || installed.has(model.id))
      .map(model => {
        const selection = selections.get(model.id)
        const quality = model.metadata?.presentation?.quality ?? ""
        return {
          id: `${model.engine}:${model.id}`, kind: "local", model, selection, quality,
          title: model.metadata?.presentation?.model_name ?? model.id,
          bytes: model.artifacts.reduce((total, artifact) => total + (artifact.bytes ?? 0), 0),
          availability: !selection ? "unavailable" : installed.has(model.id) ? "ready" : "downloadable",
          chosen: chosen?.model_id === model.id,
        }
      })
      // Low voices are listed only while chosen.
      .filter(row => row.quality !== "low" || row.chosen)
    // The browser's own voice only plays; MP3 export needs Piper. Edge does not run here.
    if (systemLanguages.has(language))
      rows.push({ id: `system:${language}`, kind: "local", selection: system, quality: "", availability: "listeningOnly", chosen: false })
    rows.push({ id: `edge:${language}`, kind: "online", selection: edge, quality: "", availability: "unavailable", chosen: false })
    rows.sort((a, b) => (a.kind === "online") - (b.kind === "online") ||
      AVAILABILITY[a.availability] - AVAILABILITY[b.availability] ||
      (QUALITY[a.quality] ?? 3) - (QUALITY[b.quality] ?? 3) || (a.title ?? "").localeCompare(b.title ?? ""))
    return { language, rows, chosen: rows.find(row => row.chosen) }
  })
  const hasVoice = section => section.rows.some(row => row.availability === "ready")
  return [ ...sections.filter(hasVoice), ...sections.filter(section => !hasVoice(section)) ]
}

/** Sections listed directly; the others sit under "All languages". */
export function relevantSections(sections, focus, preferred) {
  const relevant = sections.filter(section => (focus && section.language === languageKey(focus)) ||
    section.chosen || section.rows.some(row => row.availability === "ready"))
  if (relevant.length) return relevant
  const fallback = preferred.map(languageKey).map(key => sections.find(section => section.language === key)).find(Boolean)
  return fallback ? [ fallback ] : []
}

/** The book on screen: the picker's language, or the first ready book's when it is "auto". */
export function bookFocus(books, chosen) {
  if (chosen && chosen !== "auto") return chosen
  return books.find(book => book.status === "ready" && book.document?.language)?.document.language ?? null
}

/** The book's language comes first, as on the iPhone. */
export function focusFirst(sections, focus) {
  const key = focus ? languageKey(focus) : null
  return [ ...sections ].sort((a, b) => (b.language === key) - (a.language === key))
}

/** Only a downloaded Piper voice has files to remove. */
export const canRemove = row => row.availability === "ready" && row.model?.engine === "piper"

/** A voice that a default or a language still names cannot be removed (iPhone rule). */
export function isConfigured(preferences, modelId) {
  return [ preferences.primary, preferences.secondary, ...Object.values(preferences.languages ?? {}) ]
    .some(selection => selection?.model_id === modelId)
}
