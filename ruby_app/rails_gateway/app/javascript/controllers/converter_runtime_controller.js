import { Controller } from "@hotwired/stimulus"
import { loadConverterRuntime, loadTtsCatalog } from "runtime/converter_runtime"
import { runFirstLaunchVoices } from "runtime/first_launch_voices"
import { installedModel, installModel } from "runtime/model_installation"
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
      this.installDeviceLanguageVoices(await loadConverterRuntime(), await loadTtsCatalog())
    } catch (error) {
      console.error(error)
      this.stateValue = "failed"
    }
  }

  /** Best effort and never blocking: the ideal voice of each device language, once. */
  async installDeviceLanguageVoices(runtime, catalog) {
    try {
      await runFirstLaunchVoices({
        plan: runtime.tts_first_launch_models_json_v1,
        install: modelId => installModel(modelId),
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
