// Saved narration policy. Port of the former React client's TtsPreferences.ts (removed in the Rails cutover) with the
// same localStorage key and shape, so both clients read each other's choice.
// Storage is injected because access to localStorage itself can throw.

/**
 * @typedef {import("./tts_catalog.js").TtsSelection} TtsSelection
 * @typedef {object} TtsPreferences
 * @property {number} [policy_version]
 * @property {TtsSelection} primary
 * @property {TtsSelection | null} secondary
 * @property {boolean} allow_online_fallback
 * @property {Record<string, TtsSelection>} [language_voices] the narration plan's voice for each other language of the book
 * @property {{quotes?: boolean, parentheses?: boolean, dashes?: boolean, colons?: boolean}} [punctuation_narration]
 */

export const TTS_PREFERENCES_KEY = "ebook-tts.preferences.v1"
export const faber = Object.freeze({ engine: "piper", model_id: "pt_BR-faber-medium", voice: null })
export const system = Object.freeze({ engine: "system", model_id: null, voice: null })
export const edge = Object.freeze({ engine: "edge", model_id: null, voice: null })
export function isLowPiperSelection(selection) {
  const modelId = selection?.model_id ?? selection?.session?.model_id
  const stem = typeof modelId === "string" ? modelId.trim().toLowerCase().split(".")[0] : ""
  return selection?.engine === "piper" && /(?:^|[-_])low$/.test(stem)
}

export function availableTtsPreferences(preferences, installedManual) {
  const selection = preferences.primary
  if (!isLowPiperSelection(selection)) return preferences
  const revision = selection.session?.model_revision
  if (revision && (installedManual === null || installedManual.some(choice =>
    choice.model_id === selection.model_id && choice.session.model_revision === revision
  ))) return preferences
  return {
    ...preferences,
    primary: faber,
    secondary: preferences.secondary?.model_id === faber.model_id ? null : preferences.secondary,
  }
}

function withoutLowFallback(preferences) {
  return isLowPiperSelection(preferences.secondary)
    ? { ...preferences, secondary: null, allow_online_fallback: false }
    : preferences
}


/**
 * @param {Pick<Storage, "getItem"> | undefined} storage
 * @returns {TtsPreferences}
 */
export function loadTtsPreferences(storage) {
  try {
    const stored = storage?.getItem(TTS_PREFERENCES_KEY)
    if (stored) {
      const value = JSON.parse(stored)
      if ([ "piper", "edge", "system" ].includes(value?.primary?.engine)) return migrateUnconsentedEdgePrimary(withoutLowFallback(value))
    }
  } catch { /* An inaccessible or malformed store uses fresh defaults. */ }
  return { policy_version: 2, primary: { ...faber }, secondary: { ...system }, allow_online_fallback: false }
}

/**
 * @param {Pick<Storage, "setItem"> | undefined} storage
 * @param {TtsPreferences} value
 */
export function saveTtsPreferences(storage, value) {
  if (!storage) throw new Error("Preferences cannot be saved in this browser.")
  storage.setItem(TTS_PREFERENCES_KEY, JSON.stringify(value))
}

/**
 * Per-job overrides never mutate defaults or silently retain a saved secondary.
 * The saved online consent follows an override only where Edge is actually used:
 * as the requested secondary, or as the override primary itself (Edge as primary
 * needs that consent, and without it the converter refuses the job).
 * @param {TtsPreferences} saved
 * @param {TtsSelection | null} override
 * @param {boolean} [useSecondary]
 * @returns {TtsPreferences}
 */
export function effectiveTtsPreferences(saved, override, useSecondary = false) {
  saved = withoutLowFallback(saved)
  const secondary = useSecondary && saved.secondary && override && !(
    override.engine === saved.secondary.engine &&
    (override.model_id ?? null) === (saved.secondary.model_id ?? null) &&
    (override.voice ?? null) === (saved.secondary.voice ?? null)
  ) ? saved.secondary : null
  return structuredClone(override ? {
    ...(secondary && saved.policy_version !== undefined ? { policy_version: saved.policy_version } : {}),
    ...(footnoteNarration(saved) === "skip" ? { footnote_narration: "skip" } : {}),
    ...(saved.punctuation_narration ? { punctuation_narration: saved.punctuation_narration } : {}),
    primary: override,
    secondary,
    allow_online_fallback: (secondary !== null || override.engine === "edge") && saved.allow_online_fallback,
  } : saved)
}

export const languageKey = tag => String(tag).split(/[-_]/)[0].toLowerCase()

/** @returns {TtsPreferences} the preferences with `selection` as the default voice of `language` */
export function withLanguageChoice(preferences, language, selection) {
  return { ...preferences, policy_version: 2, languages: { ...preferences.languages, [languageKey(language)]: selection } }
}

// iPhone settings.footnoteNarration: "inline" reads each note where it is referenced (the default, so it
// is not written out); "skip" leaves the note bodies out of the narration.
export const FOOTNOTE_NARRATIONS = [ "inline", "skip" ]
export const footnoteNarration = preferences => preferences?.footnote_narration === "skip" ? "skip" : "inline"
export function withFootnoteNarration(preferences, mode) {
  const { footnote_narration: _previous, ...rest } = preferences
  return mode === "skip" ? { ...rest, footnote_narration: "skip" } : rest
}

/** @param {TtsPreferences} preferences @param {"quotes" | "parentheses"} mark */
export const narratesPunctuation = (preferences, mark) => preferences.punctuation_narration?.[mark] !== false

/**
 * @param {TtsPreferences} preferences
 * @param {"quotes" | "parentheses"} mark
 * @param {boolean} enabled
 * @returns {TtsPreferences}
 */
export function withPunctuationNarration(preferences, mark, enabled) {
  const { punctuation_narration: previous, ...rest } = preferences
  const punctuation = { ...previous, [mark]: enabled }
  const quotesOff = punctuation.quotes === false
  const parenthesesOff = punctuation.parentheses === false
  // Dashes and colons are off by default (opt-in), so only a true value is kept.
  const kept = {
    ...(quotesOff ? { quotes: false } : {}),
    ...(parenthesesOff ? { parentheses: false } : {}),
    ...(punctuation.dashes === true ? { dashes: true } : {}),
    ...(punctuation.colons === true ? { colons: true } : {}),
  }
  if (Object.keys(kept).length === 0) return rest
  return { ...rest, punctuation_narration: kept }
}

// iPhone settings.onlineFallback: consent to send failed passages (or an Edge primary) to an online voice.
// Withdrawing it moves an Edge primary back to Piper, as the converter does for saved preferences.
export const onlineFallbackAllowed = preferences => preferences?.allow_online_fallback === true
export function withOnlineFallback(preferences, allowed) {
  return migrateUnconsentedEdgePrimary({ ...preferences, allow_online_fallback: allowed })
}

/** Mirror of converter-core `TtsPreferences::migrate_unconsented_edge_primary`: an Edge primary without consent
 * becomes Faber, and a secondary that would then repeat the primary is dropped. */
export function migrateUnconsentedEdgePrimary(preferences) {
  if (preferences.primary?.engine !== "edge" || preferences.allow_online_fallback === true) return preferences
  const primary = { ...faber }
  const secondary = preferences.secondary
  const repeats = secondary && secondary.engine === primary.engine && (secondary.model_id ?? null) === primary.model_id && (secondary.voice ?? null) === primary.voice
  return { ...preferences, primary, secondary: repeats ? null : secondary }
}

// iPhone settings.automaticSystemFallback: policy 2 recovers through an installed system voice,
// policy 3 continues only through the voices the user selected; unversioned preferences stay strict.
export const automaticSystemFallback = preferences => preferences?.policy_version === 2
export const withAutomaticSystemFallback = (preferences, automatic) => ({ ...preferences, policy_version: automatic ? 2 : 3 })
