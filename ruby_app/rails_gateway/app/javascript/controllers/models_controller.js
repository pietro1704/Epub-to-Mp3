import { Controller } from "@hotwired/stimulus"
import { loadConverterRuntime, loadTtsCatalog } from "runtime/converter_runtime"
import { describeProgress } from "runtime/download_progress"
import { installedModel, installModel, removeModel } from "runtime/model_installation"
import { bookFocus, canRemove, focusFirst, isConfigured, languageOrder, modelSections, relevantSections } from "runtime/models_by_language"
import { bookQueue } from "runtime/workspace_store"
import { languageKey, loadTtsPreferences, saveTtsPreferences, withLanguageChoice } from "runtime/tts_preferences"
import { isRoboticVoice } from "runtime/native_speech"

/** Voices grouped by book language, with one default voice per language. */
export default class extends Controller {
  static targets = [ "focus", "all", "includeLow", "status", "bar" ]
  static values = { strings: Object }

  async connect() {
    const lifecycle = this.lifecycle = {}
    this.onVoices = () => this.render()
    window.speechSynthesis?.addEventListener("voiceschanged", this.onVoices)
    this.onChange = event => { if (event.target.matches?.("[data-book-picker-target='language']")) this.render() }
    document.addEventListener("change", this.onChange)
    this.unsubscribe = bookQueue.subscribe(books => { this.books = books; this.render() })
    try {
      const [ catalog, runtime ] = await Promise.all([ loadTtsCatalog(true), loadConverterRuntime() ])
      if (this.lifecycle !== lifecycle) return
      this.catalog = catalog
      // The iPhone's language list is the web's too: both keep the same Piper voices.
      this.languages = typeof runtime.tts_catalog_languages_json_v1 === "function"
        ? JSON.parse(runtime.tts_catalog_languages_json_v1("ios", 0)).languages
        : [ ...new Set(catalog.models.flatMap(model => model.languages ?? []).map(languageKey)) ].map(tag => ({ tag }))
      await this.refresh()
    } catch (error) { this.showError(error) }
  }

  disconnect() {
    this.lifecycle = null
    this.unsubscribe?.()
    document.removeEventListener("change", this.onChange)
    window.speechSynthesis?.removeEventListener("voiceschanged", this.onVoices)
  }

  async refresh() {
    const lifecycle = this.lifecycle
    const installed = await Promise.all((this.catalog?.models ?? []).map(async model => {
      try { return model.artifacts.length && await installedModel(model) ? model.id : null }
      catch { return null }
    }))
    if (this.lifecycle !== lifecycle) return
    this.installed = new Set(installed.filter(Boolean))
    this.render()
  }

  toggleLow() { this.render() }

  render() {
    if (!this.installed) return
    const preferred = Array.from(navigator.languages ?? [ navigator.language ])
    const book = bookFocus(this.books ?? [], document.querySelector("[data-book-picker-target='language']")?.value)
    const sections = focusFirst(modelSections({
      catalog: this.catalog,
      languages: languageOrder(this.languages, preferred),
      installed: this.installed,
      choices: this.preferences().languages ?? {},
      systemLanguages: new Set((window.speechSynthesis?.getVoices() ?? [])
        .filter(voice => !isRoboticVoice(voice)).map(voice => languageKey(voice.lang))),
      showLowQuality: this.includeLowTarget.checked,
    }), book)
    const focus = relevantSections(sections, book, preferred)
    this.names = new Intl.DisplayNames([ document.documentElement.lang || "en" ], { type: "language" })
    this.focusTarget.replaceChildren(...focus.map(section => this.section(section)))
    this.allTarget.replaceChildren(...sections.filter(section => !focus.includes(section)).map(section => this.section(section)))
  }

  preferences() {
    let storage
    try { storage = window.localStorage } catch { /* Storage is optional. */ }
    return loadTtsPreferences(storage)
  }

  section({ language, rows }) {
    const element = document.createElement("section")
    element.dataset.language = language
    const title = document.createElement("h4")
    title.textContent = this.names.of(language)
    element.append(title)
    for (const kind of [ "local", "online" ]) {
      const group = rows.filter(row => row.kind === kind)
      if (!group.length) continue
      const heading = document.createElement("h5")
      heading.textContent = this.stringsValue[kind]
      const list = document.createElement("ul")
      list.append(...group.map(row => this.row(language, row)))
      element.append(heading, list)
    }
    return element
  }

  row(language, row) {
    const item = document.createElement("li")
    const button = document.createElement("button")
    button.type = "button"
    const title = row.title ?? (row.kind === "online" ? "Edge" : this.stringsValue.systemVoice)
    const size = row.availability === "downloadable" ? ` ${(row.bytes / 1e6).toFixed(0)} MB` : ""
    const state = row.chosen ? this.stringsValue.isDefault : this.stringsValue[row.availability]
    button.textContent = [ title, row.quality, `${state}${size}` ].filter(Boolean).join(" · ")
    button.setAttribute("aria-pressed", String(row.chosen))
    button.disabled = [ "listeningOnly", "unavailable" ].includes(row.availability)
    button.addEventListener("click", () => this.choose(language, row))
    item.append(button)
    if (canRemove(row)) {
      const removal = document.createElement("button")
      removal.type = "button"
      removal.textContent = this.stringsValue.remove
      removal.setAttribute("aria-label", `${this.stringsValue.remove}: ${title}`)
      removal.addEventListener("click", () => this.remove(row, title))
      item.append(removal)
    }
    return item
  }

  async remove(row, title) {
    if (this.installing) return
    if (isConfigured(this.preferences(), row.model.id)) {
      this.statusTarget.textContent = this.stringsValue.removeConfigured
      return
    }
    if (!window.confirm(`${this.stringsValue.removeTitle.replace("{model}", title)}\n${this.stringsValue.removeMessage}`)) return
    try {
      this.installing = true
      await removeModel(row.model)
      this.statusTarget.textContent = this.stringsValue.removed
      this.dispatch("installed")
      await this.refresh()
    } catch (error) { this.showError(error) }
    finally { this.installing = false }
  }

  async choose(language, row) {
    if (this.installing) return
    try {
      if (row.availability === "downloadable") {
        this.installing = true
        this.statusTarget.textContent = this.stringsValue.installing
        this.barTarget.hidden = false
        this.barTarget.value = 0
        try {
          await installModel(row.model.id, progress => {
            this.barTarget.value = progress.fraction
            this.statusTarget.textContent = describeProgress(progress, {
              progress: this.stringsValue.installingProgress, measuring: this.stringsValue.installingMeasuring,
            })
          })
        } finally { this.barTarget.hidden = true }
        this.statusTarget.textContent = this.stringsValue.installed
        this.dispatch("installed")
      } else {
        saveTtsPreferences(window.localStorage, withLanguageChoice(this.preferences(), language, row.selection))
        this.statusTarget.textContent = ""
        this.dispatch("chosen")
      }
      await this.refresh()
    } catch (error) { this.showError(error) }
    finally { this.installing = false }
  }

  showError(error) { this.statusTarget.textContent = String(error.message ?? error) }
}
