import { Controller } from "@hotwired/stimulus"
import { loadConverterRuntime, loadTtsCatalog } from "runtime/converter_runtime"
import { runFirstLaunchVoices } from "runtime/first_launch_voices"
import { installedModel, installModel, modelInstallationActive } from "runtime/model_installation"
import { installedModelIds } from "runtime/language_voice"

/**
 * Shows the loading state until the Rust/WASM runtime answers with its TTS
 * catalog, and the failure message when it cannot be loaded.
 */
export default class extends Controller {
  static targets = ["loading", "failure"]
  static values = { state: { type: String, default: "loading" } }

  async connect() {
    try {
      await loadTtsCatalog()
      this.stateValue = "ready"
      this.afterFirstGesture(async () => this.installDeviceLanguageVoices(await loadConverterRuntime(), await loadTtsCatalog()))
    } catch (error) {
      console.error(error)
      this.stateValue = "failed"
    }
  }

  /** The page makes no network request on its own: the voice download starts with the first user action. */
  afterFirstGesture(callback) {
    const events = [ "pointerdown", "keydown" ]
    // The short wait lets a click that began as the first gesture (an explicit install) win.
    const run = () => { events.forEach(name => removeEventListener(name, run, true)); setTimeout(callback, 1500) }
    events.forEach(name => addEventListener(name, run, { capture: true, once: true }))
  }

  /** Best effort and never blocking: the ideal voice of each device language, once. */
  async installDeviceLanguageVoices(runtime, catalog) {
    try {
      await runFirstLaunchVoices({
        plan: runtime.tts_first_launch_models_json_v1,
        install: async modelId => {
          // An explicit install owns the lock; this background one yields and retries next launch.
          if (modelInstallationActive()) throw new Error("Another model installation is active.")
          await installModel(modelId)
        },
        installedIds: await installedModelIds(catalog, installedModel),
        languages: Array.from(navigator.languages ?? [ navigator.language ]),
        storage: localStorage,
      })
    } catch (error) { console.warn("First-launch voices skipped", error) }
  }

  /** @param {"loading" | "ready" | "failed"} state */
  stateValueChanged(state) {
    this.element.setAttribute("aria-busy", String(state === "loading"))
    this.loadingTarget.hidden = state !== "loading"
    this.failureTarget.hidden = state !== "failed"
  }
}
