import { Controller } from "@hotwired/stimulus"
import { loadTtsCatalog } from "runtime/converter_runtime"
import { describeProgress } from "runtime/download_progress"
import { installedModel, installModel } from "runtime/model_installation"
import { browserDownloadSelections, languageOptions } from "runtime/tts_catalog"

export default class extends Controller {
  static targets = [ "button", "status", "model", "includeLow", "bar" ]
  static values = { strings: Object }

  connect() {
    this.lifecycle = {}
    this.includeLowTarget.checked = false
    this.refreshModels()
  }

  disconnect() {
    this.lifecycle = null
    this.checking = null
  }

  async refreshModels() {
    const lifecycle = this.lifecycle
    const refresh = this.refreshing = {}
    const includeLow = this.includeLowTarget.checked
    this.modelTarget.disabled = true
    this.buttonTarget.disabled = true
    try {
      const catalog = await loadTtsCatalog(includeLow)
      if (this.lifecycle !== lifecycle || this.refreshing !== refresh) return
      const selected = this.modelTarget.value
      const choices = browserDownloadSelections(catalog, includeLow)
      this.models = catalog.models
      const options = languageOptions(choices, catalog.models, ({ model_id }) => new Option(
        model_id === "pt_BR-faber-medium" ? "Faber medium" : model_id, model_id
      ))
      this.modelTarget.replaceChildren(...options)
      if (choices.some(choice => choice.model_id === selected)) this.modelTarget.value = selected
      this.modelTarget.disabled = !choices.length
      this.refreshing = null
      this.check()
    } catch (error) {
      if (this.lifecycle === lifecycle && this.refreshing === refresh) this.show("error", this.describe(error))
    }
  }

  onFormReset(event) {
    if (event.target !== this.element.closest("form")) return
    queueMicrotask(() => {
      if (this.lifecycle && !event.defaultPrevented) this.refreshModels()
    })
  }

  async check() {
    const checking = this.checking = {}
    const modelId = this.modelTarget.value
    if (this.installing || this.refreshing) return
    this.show("idle")
    this.buttonTarget.disabled = !modelId
    if (!modelId) return
    try {
      const model = this.models.find(candidate => candidate.id === modelId)
      const installed = model && await installedModel(model)
      if (checking === this.checking && !this.refreshing && installed) this.show("installed")
    } catch (error) {
      if (checking === this.checking && !this.refreshing) this.show("error", this.describe(error))
    }
  }

  async install() {
    const modelId = this.modelTarget.value
    if (!modelId || this.installing || this.refreshing) return
    this.checking = null
    this.installing = modelId
    this.buttonTarget.disabled = true
    this.show("installing")
    try {
      await installModel(modelId, progress => this.showProgress(progress))
      if (this.lifecycle) this.dispatch("installed")
      if (this.lifecycle && this.modelTarget.value === modelId) this.show("installed")
    } catch (error) {
      if (this.lifecycle && this.modelTarget.value === modelId) this.show("error", this.describe(error))
    } finally {
      this.installing = null
      if (this.lifecycle && !this.refreshing) {
        this.buttonTarget.disabled = !this.modelTarget.value
        if (this.modelTarget.value !== modelId) this.check()
      }
    }
  }

  describe(error) {
    if ([ "NotAllowedError", "SecurityError", "NotSupportedError" ].includes(error.name)) return this.stringsValue.storageBlocked
    return String(error.message ?? error)
  }

  showProgress(progress) {
    this.barTarget.hidden = false
    this.barTarget.value = progress.fraction
    this.statusTarget.textContent = describeProgress(progress, {
      progress: this.stringsValue.installingProgress, measuring: this.stringsValue.installingMeasuring,
    })
  }

  show(state, error) {
    this.barTarget.hidden = state !== "installing"
    this.element.dataset.installState = state
    this.statusTarget.textContent = error ?? this.stringsValue[state] ?? ""
  }
}
