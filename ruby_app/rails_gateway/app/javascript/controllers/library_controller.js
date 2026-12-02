import { Controller } from "@hotwired/stimulus"
import { SORTS, arrangeLibrary } from "runtime/library_view"
import { libraryWorkspace } from "runtime/library_workspace"
import { openLibraryBook } from "runtime/library_open"
import { syncQueueToLibrary } from "runtime/library_sync"
import { bookQueue, readerSession } from "runtime/workspace_store"

/** Library tab: books kept in this browser, sorted and searched like the iPhone library, with a per-book menu. */
export default class extends Controller {
  static targets = [ "list", "row", "empty", "emptyLibrary", "noResults", "search", "sort", "tag", "error" ]
  static outlets = [ "book-picker" ]

  async connect() {
    this.sortTarget.replaceChildren(...SORTS.map(sort => new Option(this.element.dataset[`sort${sort[0].toUpperCase()}${sort.slice(1)}`] ?? sort, sort)))
    try {
      this.workspace = await libraryWorkspace()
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
    this.render()
  }

  disconnect() { this.stopSync?.() }

  render() {
    if (!this.workspace) return
    const allBooks = this.workspace.library.list()
    const tag = this.renderTags(allBooks)
    const books = arrangeLibrary(allBooks, { sort: this.sortTarget.value || "lastPlayed", query: this.searchTarget.value, tag })
    this.emptyTarget.hidden = books.length > 0
    this.emptyLibraryTarget.hidden = allBooks.length > 0
    this.noResultsTarget.hidden = allBooks.length === 0
    this.listTarget.replaceChildren(...books.map(book => {
      const row = this.rowTarget.content.firstElementChild.cloneNode(true)
      row.dataset.bookId = book.id
      row.querySelector("[data-field=title]").textContent = book.title
      row.querySelector("[data-field=author]").textContent = book.author ?? ""
      return row
    }))
  }

  renderTags(books) {
    const tags = [...new Set(books.flatMap(book => book.tags))].sort()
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
      button.disabled = false
    }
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
