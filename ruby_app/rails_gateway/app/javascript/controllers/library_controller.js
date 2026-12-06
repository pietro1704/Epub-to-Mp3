import { Controller } from "@hotwired/stimulus"
import { SORTS, arrangeLibrary, wasmRecentOrder } from "runtime/library_view"
import { loadConverterRuntime } from "runtime/converter_runtime"
import { libraryWorkspace } from "runtime/library_workspace"
import { openLibraryBook } from "runtime/library_open"
import { syncQueueToLibrary } from "runtime/library_sync"
import { bookQueue, conversionWorkspace, readerSession } from "runtime/workspace_store"

/** Library tab: books kept in this browser, sorted and searched like the iPhone library, with a per-book menu. */
export default class extends Controller {
  static targets = [ "list", "row", "empty", "emptyLibrary", "noResults", "search", "sort", "tag", "error" ]
  static outlets = [ "book-picker" ]

  async connect() {
    this.sortTarget.replaceChildren(...SORTS.map(sort => new Option(this.element.dataset[`sort${sort[0].toUpperCase()}${sort.slice(1)}`] ?? sort, sort)))
    this.conversionState = null
    // The recent order is converter-core's; the wasm bindings load asynchronously (once per page).
    const runtime = loadConverterRuntime().then(wasmRecentOrder).catch(() => undefined)
    try {
      this.workspace = await libraryWorkspace()
      this.recentOrder = await runtime
    } catch (error) {
      this.errorTarget.textContent = error.message
      this.errorTarget.hidden = false
      return
    }
    if (!this.element.isConnected) return
    this.stopSync = syncQueueToLibrary(bookQueue, this.workspace.books, {
      onImported: () => this.render(),
      onError: (id, error) => { this.errorTarget.textContent = error.message; this.errorTarget.hidden = false }
    })
    conversionWorkspace().then(workspace => {
      if (!this.element.isConnected) return
      this.conversion = workspace
      this.stopConversion = workspace.subscribe(state => {
        this.conversionState = state
        this.render()
      })
    }).catch(() => undefined)
    this.render()
  }

  disconnect() {
    this.stopSync?.()
    this.stopConversion?.()
  }

  downloadingStatus(bookId) {
    const state = this.conversionState
    if (!state || state.phase !== "converting" || state.activeBookId !== bookId) return null
    const completed = state.snapshot?.chaptersCompleted
    const total = state.snapshot?.chaptersTotal
    if (Number.isFinite(completed) && Number.isFinite(total) && total > 0) {
      return this.element.dataset.downloadingProgress
        .replace("{completed}", String(completed))
        .replace("{total}", String(total))
    }
    return this.element.dataset.downloading
  }

  render() {
    if (!this.workspace) return
    const openMenus = new Set(
      [ ...this.listTarget.querySelectorAll("li[data-book-id] details[open]") ]
        .map(details => details.closest("[data-book-id]")?.dataset.bookId)
        .filter(Boolean)
    )
    const openEditors = new Map(
      [ ...this.listTarget.querySelectorAll("li[data-book-id] form[data-role=tag-editor]:not([hidden])") ]
        .map(form => [ form.closest("[data-book-id]")?.dataset.bookId, form.querySelector("[data-field=tags-input]")?.value ?? "" ])
        .filter(([ id ]) => Boolean(id))
    )
    const allBooks = this.workspace.library.list()
    const tag = this.renderTags(allBooks)
    const books = arrangeLibrary(allBooks, { sort: this.sortTarget.value || "lastPlayed", query: this.searchTarget.value, tag, recentOrder: this.recentOrder })
    this.emptyTarget.hidden = books.length > 0
    this.emptyLibraryTarget.hidden = allBooks.length > 0
    this.noResultsTarget.hidden = allBooks.length === 0
    this.listTarget.replaceChildren(...books.map(book => {
      const row = this.rowTarget.content.firstElementChild.cloneNode(true)
      row.dataset.bookId = book.id
      row.querySelector("[data-field=title]").textContent = book.title
      row.querySelector("[data-field=author]").textContent = book.author ?? ""
      const tagsEl = row.querySelector("[data-field=tags]")
      tagsEl.textContent = book.tags.join(", ")
      tagsEl.hidden = book.tags.length === 0
      const statusText = this.downloadingStatus(book.id)
      const statusEl = row.querySelector("[data-field=status]")
      statusEl.textContent = statusText ?? ""
      statusEl.hidden = !statusText
      const downloadBtn = row.querySelector("[data-role=download]")
      const cancelBtn = row.querySelector("[data-role=cancel-download]")
      if (statusText) {
        row.dataset.downloading = "true"
        downloadBtn.disabled = true
        cancelBtn.hidden = false
        cancelBtn.disabled = Boolean(this.conversionState?.cancelling)
      }
      if (openMenus.has(book.id)) row.querySelector("details").open = true
      if (openEditors.has(book.id)) {
        const form = row.querySelector("[data-role=tag-editor]")
        form.hidden = false
        form.querySelector("[data-field=tags-input]").value = openEditors.get(book.id)
      }
      return row
    }))
  }

  renderTags(books) {
    const tags = [ ...new Set(books.flatMap(book => book.tags)) ].sort()
    const selectedTag = this.tagTarget.value
    this.tagTarget.replaceChildren(this.tagTarget.options[0], ...tags.map(tag => new Option(tag, tag)))
    this.tagTarget.value = tags.includes(selectedTag) ? selectedTag : ""
    this.tagTarget.hidden = tags.length === 0
    return this.tagTarget.value || null
  }

  bookId(event) { return event.currentTarget.closest("[data-book-id]").dataset.bookId }

  chooseBook() { document.getElementById("book-files")?.click() }

  async open(event) {
    const opened = await openLibraryBook({ books: this.workspace.books, queue: bookQueue, session: readerSession }, this.bookId(event))
    if (!opened) this.showOpenFailed()
    this.render()
  }

  editTags(event) {
    const row = event.currentTarget.closest("[data-book-id]")
    const book = this.workspace.library.find(row.dataset.bookId)
    if (!book) return
    const form = row.querySelector("[data-role=tag-editor]")
    const input = form.querySelector("[data-field=tags-input]")
    input.value = book.tags.join(", ")
    form.hidden = false
    input.focus()
  }

  saveTags(event) {
    event.preventDefault()
    const row = event.currentTarget.closest("[data-book-id]")
    const input = event.currentTarget.querySelector("[data-field=tags-input]")
    const tags = input.value.split(",").map(tag => tag.trim()).filter(Boolean)
    this.workspace.library.setTags(row.dataset.bookId, tags)
    event.currentTarget.hidden = true
    const details = event.currentTarget.closest("details")
    if (details) details.open = false
    this.render()
  }

  cancelTags(event) {
    event.currentTarget.closest("[data-role=tag-editor]").hidden = true
  }

  async download(event) {
    const button = event.currentTarget
    const id = this.bookId(event)
    button.disabled = true
    this.errorTarget.hidden = true
    try {
      const file = await this.workspace.books.read(id)
      if (!this.element.isConnected) return
      const started = file && this.hasBookPickerOutlet && await this.bookPickerOutlet.downloadBook(id, file)
      if (!started) this.showOpenFailed()
    } catch {
      this.showOpenFailed()
    } finally {
      button.disabled = Boolean(this.downloadingStatus(id))
    }
  }

  async cancelDownload(event) {
    const id = this.bookId(event)
    if (this.conversionState?.activeBookId !== id) return
    await this.conversion?.cancelCurrent()
  }

  showOpenFailed() {
    this.errorTarget.textContent = this.element.dataset.openFailed
    this.errorTarget.hidden = false
  }

  async remove(event) {
    const id = this.bookId(event)
    const book = this.workspace.library.find(id)
    if (!book || !window.confirm(this.element.dataset.removeConfirm.replace("{title}", () => book.title))) return

    this.errorTarget.hidden = true
    try {
      await this.workspace.books.remove(id)
    } catch {
      this.errorTarget.textContent = this.element.dataset.removeFailed
      this.errorTarget.hidden = false
      return
    }
    this.render()
  }
}
