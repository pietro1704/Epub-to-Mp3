// First launch: download the ideal Piper voice of each device language. Rust owns which voice and
// which licences qualify (`tts_first_launch_models_json_v1`); this only runs the installer once per
// voice and retries a failed download at the next launch.
// The browser runs the Linux catalog targets, as the language resolver does.
const PLATFORM = "Linux"

const KEY = "ebook-tts:first-launch-voices:v1"

/**
 * @param {{plan?: (request: string) => string, install: (id: string) => Promise<void>, installedIds: string[],
 *   languages: string[], storage: Pick<Storage, "getItem" | "setItem">}} options
 * @returns {Promise<string[]>} the voices installed by this call
 */
export async function runFirstLaunchVoices({ plan, install, installedIds, languages, storage }) {
  if (typeof plan !== "function") return []
  let voices
  try {
    voices = JSON.parse(plan(JSON.stringify({
      schema_version: 1, device_languages: languages, installed_model_ids: installedIds, platform: PLATFORM,
    }))).models ?? []
  } catch { return [] }
  let tried
  try { tried = new Set(JSON.parse(storage.getItem(KEY) ?? "[]")) } catch { tried = new Set() }
  const done = []
  for (const voice of voices.filter(voice => !tried.has(voice.model_id))) {
    try { await install(voice.model_id) } catch { continue }
    tried.add(voice.model_id)
    storage.setItem(KEY, JSON.stringify([ ...tried ].sort()))
    done.push(voice.model_id)
  }
  return done
}
