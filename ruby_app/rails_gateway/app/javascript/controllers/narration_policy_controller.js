import { Controller } from "@hotwired/stimulus"
import { loadTtsCatalog } from "runtime/converter_runtime"
import { installedModel } from "runtime/model_installation"
import { loadConverterRuntime } from "runtime/converter_runtime"
import { installedModelIds, preferencesForBook } from "runtime/language_voice"
import { installedManualBrowserSelections, listedBrowserSelections, languageOptions } from "runtime/tts_catalog"
import { availableTtsPreferences, effectiveTtsPreferences, overrideDecisionRule, faber, loadTtsPreferences, saveTtsPreferences, system, footnoteNarration, withFootnoteNarration, onlineFallbackAllowed, withOnlineFallback, automaticSystemFallback, withAutomaticSystemFallback } from "runtime/tts_preferences"
import { narratesPunctuation, withPunctuationNarration } from "runtime/tts_preferences"

const key = selection => selection?.model_id ?? selection?.engine ?? "none"

export default class extends Controller {
  static targets = [ "primary", "secondary", "inherit", "override", "manual", "reserve", "error", "footnotes", "quotes", "parentheses", "online", "automaticSystem" ]
  static values = { strings: Object }

  async connect() {
    const lifecycle = this.lifecycle = {}
    try { this.storage = window.localStorage } catch { /* Storage is optional for a per-job choice. */ }
    this.preferences = loadTtsPreferences(this.storage)
    this.installedManual = null
    this.initialized = false
    try {
      const catalog = await loadTtsCatalog()
      if (this.lifecycle !== lifecycle) return
      this.catalogModels = catalog.models
      this.models = listedBrowserSelections(catalog)
      await this.refreshInstalledManual()
      if (this.lifecycle !== lifecycle) return
      this.initialized = true
      this.restoreDefaults()
    } catch (error) {
      if (this.lifecycle === lifecycle) this.showError(error)
    }
  }

  disconnect() { this.lifecycle = null }

  async refreshInstalledManual() {
    const refresh = this.manualRefresh = {}
    let installed = []
    try {
      const catalog = await loadTtsCatalog(true)
      this.manualModels = catalog.models
      installed = await installedManualBrowserSelections(catalog, installedModel)
    } catch { /* Installed manual voices are optional. */ }
    if (!this.lifecycle || this.manualRefresh !== refresh) return
    this.installedManual = installed
    if (this.initialized) this.render()
  }

  get primaryChoices() { return [ ...this.models, ...(this.installedManual ?? []) ] }

  onFormReset(event) {
    if (event.target !== this.element.form) return
    queueMicrotask(() => {
      if (this.lifecycle && this.initialized && !event.defaultPrevented) this.restoreDefaults()
    })
  }

  restoreDefaults() {
    this.preferences = loadTtsPreferences(this.storage)
    this.inheritTarget.checked = true
    this.reserveTarget.checked = false
    this.errorTarget.hidden = true
    this.manual = this.primaryChoices.find(choice => key(choice) === key(availableTtsPreferences(this.preferences, this.installedManual).primary)) ?? this.models[0]
    this.render()
  }

  // Capture the choice once for all books in the submitted batch.
  async capture(language) {
    const saved = this.storage ? loadTtsPreferences(this.storage) : this.preferences
    const [ bindings, catalog ] = await Promise.all([ loadConverterRuntime(), loadTtsCatalog() ])
    const installedIds = await installedModelIds(catalog, installedModel)
    const book = await preferencesForBook(saved, language, { resolve: bindings.tts_resolve_language_model_json_v1, installedIds })
    return effectiveTtsPreferences(availableTtsPreferences(book, this.installedManual), this.inheritTarget.checked ? null : this.manual, this.reserveTarget.checked, overrideDecisionRule(bindings))
  }

  onLanguageDefault() {
    if (!this.initialized) return
    this.preferences = loadTtsPreferences(this.storage)
  }

  change(event) {
    if (!this.initialized) return
    const control = event.target
    let next = { ...this.preferences, policy_version: this.preferences.policy_version ?? 2 }
    if (control === this.primaryTarget) {
      next.primary = this.primaryChoices.find(choice => key(choice) === control.value)
      if (!next.primary) return
      next.secondary = null
    } else if (control === this.secondaryTarget) {
      next.primary = availableTtsPreferences(this.preferences, this.installedManual).primary
      next.secondary = control.value === "system" ? system : this.models.find(choice => key(choice) === control.value) ?? null
    } else if (control === this.onlineTarget) {
      Object.assign(next, withOnlineFallback(this.preferences, control.checked))
    } else if (control === this.automaticSystemTarget) {
      Object.assign(next, withAutomaticSystemFallback(this.preferences, control.checked))
    } else if (control === this.footnotesTarget) {
      Object.assign(next, withFootnoteNarration(this.preferences, control.checked ? "inline" : "skip"))
      if (!control.checked) next.footnote_narration = "skip"
      else delete next.footnote_narration
    } else if (control === this.quotesTarget || control === this.parenthesesTarget) {
      next = withPunctuationNarration(next, control === this.quotesTarget ? "quotes" : "parentheses", control.checked)
    } else {
      if (![ this.manualTarget, this.inheritTarget, this.reserveTarget ].includes(control)) return
      if (control === this.manualTarget) this.manual = this.primaryChoices.find(choice => key(choice) === control.value)
      this.render()
      return
    }
    try {
      saveTtsPreferences(this.storage, next)
      this.preferences = next
      this.errorTarget.hidden = true
    } catch (error) { this.showError(error) }
    this.render()
  }

  showError(error) {
    this.errorTarget.textContent = String(error.message ?? error)
    this.errorTarget.hidden = false
  }

  choices(select, choices, selected) {
    const options = new Map()
    for (const selection of choices) {
      const id = key(selection)
      if (options.has(id)) continue
      const label = id === "none" ? this.stringsValue.none : id === "system" ? this.stringsValue.system :
        id === "edge" ? id + " — " + this.stringsValue.unavailable : id === faber.model_id ? "Faber medium" : id
      options.set(id, { selection, id, label })
    }
    const models = [ ...(this.catalogModels ?? []), ...(this.manualModels ?? []) ]
    const entries = Array.from(options.values())
    select.replaceChildren(...languageOptions(entries.map(({ selection, id }) => ({ ...selection, id })), models, ({ id }) => {
      const option = new Option(options.get(id).label, id)
      option.disabled = id === "edge"
      return option
    }))
    select.value = key(selected)
    select.disabled = false
  }

  render() {
    const { primary, secondary } = availableTtsPreferences(this.preferences, this.installedManual)
    this.choices(this.primaryTarget, [ primary, ...this.primaryChoices ], primary)
    this.choices(this.secondaryTarget, [ null, system, secondary, ...this.models ].filter(choice => key(choice) !== key(primary)), secondary)
    this.choices(this.manualTarget, this.primaryChoices, this.manual)
    this.onlineTarget.checked = onlineFallbackAllowed(this.preferences)
    this.automaticSystemTarget.checked = automaticSystemFallback(this.preferences)
    this.footnotesTarget.checked = footnoteNarration(this.preferences) === "inline"
    this.quotesTarget.checked = narratesPunctuation(this.preferences, "quotes")
    this.parenthesesTarget.checked = narratesPunctuation(this.preferences, "parentheses")
    const inherited = this.inheritTarget.checked
    this.overrideTarget.hidden = inherited
    this.reserveTarget.disabled = !secondary || key(secondary) === key(this.manual)
    if (this.reserveTarget.disabled) this.reserveTarget.checked = false
    this.dispatch("rendered")
  }
}
