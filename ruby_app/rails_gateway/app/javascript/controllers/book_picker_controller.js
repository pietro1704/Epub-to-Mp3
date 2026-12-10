import { Controller } from "@hotwired/stimulus"
import { loadConverterRuntime, loadTtsCatalog } from "runtime/converter_runtime"
import { chapterRangeChange, chapterRangeView } from "runtime/chapter_range_picker"
import { convertReadiness } from "runtime/convert_readiness"
import { installedModel, pendingModelInstallation } from "runtime/model_installation"
import { skippedPagesNotice } from "runtime/pdf_skipped_notice"
import { bookQueue, conversionWorkspace, readerSession } from "runtime/workspace_store"

export default class extends Controller {
  static targets = ["files", "folder", "list", "row", "empty", "count", "error", "submit", "chapters", "language", "readiness", "reason", "install",
    "rangeAll", "rangeSome", "rangeFrom", "rangeTo", "rangeHint"]
  static outlets = [ "narration-policy" ]
  static values = {
    uploading: String, ready: String, failed: String, idle: String, busy: String, missing: String,
    oversized: String, unsupported: String, sampleFailed: String, skippedOne: String, skippedOther: String,
    preparing: String, notInstalled: String,
  }

  connect() {
    this.convertRequest = ({ detail }) => { detail.started = this.convertBook(detail.bookId) }
    document.addEventListener("reader:convert", this.convertRequest)
    // The test page converts with a fixture synthesis, which needs no model files.
    this.gated = !document.querySelector('meta[name="conversion-test-fixture"]')
    this.installedModels = new Map()
    this.modelsChanged = () => { this.installedModels.clear(); this.refreshReadiness() }
    this.choicesChanged = () => queueMicrotask(() => this.refreshReadiness())
    document.addEventListener("model-installation:changed", this.modelsChanged)
    window.addEventListener("focus", this.modelsChanged)
    for (const type of [ "change", "models:chosen", "narration-policy:rendered" ]) this.element.addEventListener(type, this.choicesChanged)
    this.chapterRangeRule = null
    loadConverterRuntime().then((wasm) => {
      if (!this.element.isConnected) return
      this.chapterRangeRule = typeof wasm.chapter_range_json_v1 === "function"
        ? (request) => JSON.parse(wasm.chapter_range_json_v1(JSON.stringify(request)))
        : null
      this.renderRange()
    }).catch(() => undefined)
    this.unsubscribe = bookQueue.subscribe((books) => { this.render(books); this.renderRange(); this.refreshReadiness() })
    conversionWorkspace().then((workspace) => {
      if (!this.element.isConnected) return
      this.workspace = workspace
      this.unsubscribeWorkspace = workspace.subscribe((state) => this.showWorkspaceError(state.error))
    })
  }
  disconnect() {
    document.removeEventListener("reader:convert", this.convertRequest)
    document.removeEventListener("model-installation:changed", this.modelsChanged)
    window.removeEventListener("focus", this.modelsChanged)
    for (const type of [ "change", "models:chosen", "narration-policy:rendered" ]) this.element.removeEventListener(type, this.choicesChanged)
    this.checking = null
    this.unsubscribe?.()
    this.unsubscribeWorkspace?.()
  }

  reset() {
    this.element.reset()
    for (const book of bookQueue.snapshot()) bookQueue.remove(book.id)
    this.showError("")
    this.renderRange()
  }

  /** Shows the chapters field's range in the All chapters / From-To picker. */
  renderRange() {
    const view = chapterRangeView(this.chaptersTarget.value, bookQueue.snapshot(), { rule: this.chapterRangeRule })
    this.rangeAllTarget.checked = view.all
    this.rangeSomeTarget.checked = !view.all
    this.rangeAllTarget.disabled = this.rangeSomeTarget.disabled = !view.enabled
    for (const [ select, bound ] of [ [ this.rangeFromTarget, "from" ], [ this.rangeToTarget, "to" ] ]) {
      const blank = new Option("", "")
      blank.disabled = true
      select.replaceChildren(blank, ...view.options.map((option) => {
        const element = new Option(option.label, String(option.value))
        element.disabled = bound === "to" && option.toDisabled
        return element
      }))
      select.value = view[bound] === null ? "" : String(view[bound])
      select.disabled = !view.listsEnabled
    }
    this.rangeHintTarget.hidden = view.enabled
  }

  rangeMode(event) { this.writeRange({ all: event.target.value === "all" }) }
  rangeFrom(event) { this.writeRange({ from: Number(event.target.value) }) }
  rangeTo(event) { this.writeRange({ to: Number(event.target.value) }) }

  writeRange(change) {
    const view = chapterRangeView(this.chaptersTarget.value, bookQueue.snapshot(), { rule: this.chapterRangeRule })
    if (!view.chapters.length) return
    this.chaptersTarget.value = chapterRangeChange(this.chaptersTarget.value, view.chapters, change, { rule: this.chapterRangeRule })
    this.renderRange()
  }

  choose(event) {
    this.add(event.target.files)
    event.target.value = ""
  }

  folder() { this.folderTarget.click() }

  add(files) {
    const messages = { oversized: this.oversizedValue, unsupported: this.unsupportedValue }
    this.showError(bookQueue.add(files).map(({ code, fileName }) => `${fileName}: ${messages[code]}`).join("\n"))
  }

  dragOver(event) { event.preventDefault() }

  drop(event) {
    event.preventDefault()
    if (event.dataTransfer.files.length) {
      this.add(event.dataTransfer.files)
      return
    }
    const id = event.dataTransfer.getData("application/x-epub-queue-id")
    const row = event.target.closest("[data-book-id]")
    const books = bookQueue.snapshot()
    const index = books.findIndex((book) => book.id === row?.dataset.bookId)
    const after = row && event.clientY > row.getBoundingClientRect().top + row.getBoundingClientRect().height / 2
    bookQueue.moveTo(id, index < 0 ? books.length : index + Number(after))
  }

  dragStart(event) {
    const row = event.target.closest("[data-book-id]")
    event.dataTransfer.setData("application/x-epub-queue-id", row.dataset.bookId)
    event.dataTransfer.effectAllowed = "move"
  }

  remove(event) { bookQueue.remove(this.bookId(event)) }
  read(event) {
    const book = bookQueue.snapshot().find((book) => book.id === this.bookId(event))
    if (book?.status === "ready") readerSession.open(book)
  }
  up(event) { bookQueue.move(this.bookId(event), -1) }
  down(event) { bookQueue.move(this.bookId(event), 1) }
  bookId(event) { return event.target.closest("[data-book-id]").dataset.bookId }

  async sample(event) {
    const button = event.currentTarget
    button.disabled = true
    try {
      const response = await fetch("/sample.epub")
      if (!response.ok) throw new Error(`Sample request failed: HTTP ${response.status}`)
      this.add([new File([await response.blob()], "sample.epub", { type: "application/epub+zip" })])
    } catch {
      this.showError(this.sampleFailedValue)
    } finally { button.disabled = false }
  }

  async submit(event) {
    event.preventDefault()
    if (this.blocked) return
    this.submitting = true
    this.submitTarget.disabled = true
    this.submitTarget.textContent = this.busyValue
    this.showError("")
    try {
      const books = await bookQueue.readyBooks()
      if (!this.element.isConnected) return
      this.showError(books.length ? "" : this.missingValue)
      if (books.length) this.start(books, await conversionWorkspace())
    } finally {
      this.submitting = false
      this.submitTarget.disabled = this.blocked
      this.submitTarget.textContent = this.idleValue
    }
  }

  /** Keeps Convert disabled, with the reason, until the chosen voices can produce MP3. */
  async refreshReadiness() {
    if (!this.gated) return
    const checking = this.checking = {}
    if (this.blocked === undefined) this.showReadiness({ state: "preparing" })
    let readiness
    try {
      const catalog = await loadTtsCatalog(true)
      const language = this.languageTarget.value
      const books = bookQueue.snapshot().filter(book => book.status === "ready")
      const choices = await Promise.all((books.length ? books : [ undefined ]).map(async book => this.hasNarrationPolicyOutlet
        ? this.narrationPolicyOutlet.capture(language === "auto" ? book?.document?.language : language) : undefined))
      readiness = await convertReadiness(choices.filter(Boolean), {
        catalog, pendingInstallation: pendingModelInstallation, installed: model => this.isInstalled(model),
      })
    } catch (error) {
      // Without a catalog or storage check, the converter reports its own reason.
      console.error(error)
      readiness = { state: "ready" }
    }
    if (this.checking === checking) this.showReadiness(readiness)
  }

  /** Hashing a model is expensive; the answer holds until a model changes. */
  isInstalled(model) {
    if (!this.installedModels.has(model.id)) this.installedModels.set(model.id, installedModel(model).catch(() => false))
    return this.installedModels.get(model.id)
  }

  showReadiness({ state, modelId }) {
    this.blocked = state !== "ready"
    this.missingModel = modelId
    this.submitTarget.disabled = this.blocked || Boolean(this.submitting)
    this.readinessTarget.hidden = !this.blocked
    this.reasonTarget.textContent = !this.blocked ? ""
      : state === "missing" ? this.notInstalledValue.replace("{model}", modelId) : this.preparingValue
    this.installTarget.hidden = state !== "missing"
  }

  /** Leads to the explicit install control; nothing is downloaded here. */
  showInstall() {
    const details = this.element.querySelector('[data-controller~="model-install"]')
    if (!details) return
    details.open = true
    const select = details.querySelector("select")
    if (Array.from(select.options).some(option => option.value === this.missingModel)) {
      select.value = this.missingModel
      select.dispatchEvent(new Event("change", { bubbles: true }))
    }
    const button = details.querySelector("button")
    button.scrollIntoView({ block: "center" })
    ;(button.disabled ? select : button).focus()
  }

  async downloadBook(bookId, file) {
    if (!bookQueue.snapshot().some(book => book.id === bookId)) bookQueue.add([file], { ids: [bookId] })
    await bookQueue.waitForInspection(bookId)
    await conversionWorkspace()
    return this.element.isConnected && this.convertBook(bookId, { keepTab: false })
  }

  /** Converts one whole book; a listener stays in the reader while it runs. */
  convertBook(bookId, { keepTab = true } = {}) {
    const book = bookQueue.snapshot().find(book => book.id === bookId)
    if (!this.workspace || book?.status !== "ready" || !book.document?.chapters.length) return false
    this.showError("")
    this.start([ book ], this.workspace, { chapters: undefined, keepTab })
    return true
  }

  /**
   * Starts a batch, or queues the books after the running one (P-16, P-17).
   * The workspace reports a rejected start as state.error.
   */
  async start(books, workspace, overrides = {}) {
    const language = this.languageTarget.value
    let items
    try {
      items = await this.captureItems(books, language, overrides)
    } catch (error) {
      this.showError(error instanceof Error ? error.message : String(error))
      return
    }
    this.enqueue(items, workspace)
  }

  captureItems(books, language, overrides) {
    return Promise.all(books.map(async (book) => ({
      preferences: this.hasNarrationPolicyOutlet
        ? await this.narrationPolicyOutlet.capture(language === "auto" ? book.document?.language : language) : undefined,
      document: book.document, fileName: book.file.name, bookId: book.id,
      chapters: this.chaptersTarget.value.trim() || undefined, language: language === "auto" ? undefined : language,
      ...overrides,
    })))
  }

  enqueue(items, workspace) {
    let started
    if (workspace.state.phase === "converting") started = workspace.enqueue(items)
    // A paused batch keeps its books; the new ones join it and it resumes.
    else if (workspace.state.queuePaused) started = workspace.enqueue(items).then(() => workspace.resumeQueue())
    else started = workspace.submit(items)
    started.catch((error) => console.error(error))
  }

  /** @param {string | undefined} message */
  showWorkspaceError(message) {
    if (message) this.showError(message)
  }

  showError(message) {
    this.errorTarget.textContent = message
    this.errorTarget.hidden = !message
  }

  render(books) {
    const focused = document.activeElement
    const focusedId = focused?.closest("[data-book-id]")?.dataset.bookId
    const focusedAction = focused?.getAttribute("data-action")
    this.countTarget.textContent = String(books.length)
    this.emptyTarget.hidden = books.length > 0
    this.listTarget.replaceChildren(...books.map((book, index) => {
      const row = this.rowTarget.content.firstElementChild.cloneNode(true)
      row.dataset.bookId = book.id
      row.dataset.status = book.status
      const text = (field, value) => { row.querySelector(`[data-field=${field}]`).textContent = value }
      text("name", `${index + 1}. ${book.file.name}`)
      text("title", book.document?.bookTitle ?? "")
      text("author", book.document?.bookAuthor ?? "")
      text("size", `${(book.file.size / 1024 / 1024).toFixed(2)} MB`)
      text("status", book.status === "ready" ? this.readyValue : book.status === "error" ? this.failedValue : this.uploadingValue)
      const skipped = skippedPagesNotice(book.document?.skippedPages, this.skippedOneValue, this.skippedOtherValue)
      text("skipped", skipped)
      row.querySelector("[data-field=skipped]").hidden = !skipped
      text("error", book.error ?? "")
      row.querySelector("[data-field=error]").hidden = !book.error
      row.querySelector("[data-action='book-picker#up']").disabled = index === 0
      row.querySelector("[data-action='book-picker#down']").disabled = index === books.length - 1
      row.querySelector("[data-action='book-picker#read']").disabled = book.status !== "ready"
      return row
    }))
    if (focusedId && focusedAction) {
      const row = Array.from(this.listTarget.children).find((row) => row.dataset.bookId === focusedId)
      const button = row?.querySelector(`[data-action='${focusedAction}']`)
      if (button && !button.disabled) button.focus()
    }
  }
}
