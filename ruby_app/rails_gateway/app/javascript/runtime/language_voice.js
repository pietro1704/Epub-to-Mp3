// The voice a book in a given language narrates with. The rule lives in Rust
// (converter-core `language_model_resolution`, the same one iOS and Flutter use);
// this module only builds its request from what the browser knows and applies its answer.
import { automaticSystemFallback, onlineFallbackAllowed } from "runtime/tts_preferences"

/** The browser runs the Linux catalog targets (see the WASM resolver tests). */
export const RESOLVER_PLATFORM = "Linux"

/** Ids of the catalog models whose files are installed in this browser. */
export async function installedModelIds(catalog, installedModel) {
  const ids = await Promise.all((catalog?.models ?? []).map(async model => {
    try { return model.artifacts.length && await installedModel(model) ? model.id : null } catch { return null }
  }))
  return ids.filter(Boolean)
}

/**
 * The preferences for one book. `resolve` is the WASM `tts_resolve_language_model_json_v1`.
 * A usable local voice becomes the primary; otherwise the saved preferences stand, so the job
 * reports its own actionable reason (model missing, listening-only system voice).
 */
export async function preferencesForBook(preferences, language, { resolve, installedIds = [], systemVoices = [] }) {
  const { languages, ...base } = preferences
  if (!language || !resolve) return base
  let resolution
  try {
    resolution = JSON.parse(resolve(JSON.stringify({
    schema_version: 1,
    book_language: language,
    per_language_choices: languages ?? {},
    primary: base.primary,
    allow_online_fallback: onlineFallbackAllowed(base),
    allow_automatic_system_voice_fallback: base.policy_version === undefined ? true : automaticSystemFallback(base),
    installed_model_ids: installedIds,
    system_voices: systemVoices,
    platform: RESOLVER_PLATFORM,
    })))
  } catch { return base } // The saved preferences stand; the job reports its own reason.
  const primary = resolution.status === "selected" ? resolution.selection : undefined
  if (!primary) return base
  const same = base.secondary?.engine === primary.engine && (base.secondary.model_id ?? null) === (primary.model_id ?? null)
  return { ...base, primary, secondary: same ? null : base.secondary }
}
