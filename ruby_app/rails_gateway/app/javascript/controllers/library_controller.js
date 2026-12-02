import { Controller } from "@hotwired/stimulus"
import { SORTS, arrangeLibrary } from "runtime/library_view"
import { libraryWorkspace } from "runtime/library_workspace"

/** Library tab: books kept in this browser, sorted and searched like the iPhone library, with a per-book menu. */
export default class extends Controller {
  static targets = [ "list", "row", "empty", "search", "sort", "error" ]

  async connect() {
    this.sortTarget.replaceChildren(...SORTS.map(sort => new Option(this.element.dataset[`sort${sort[0].toUpperCase()}${sort.slice(1)}`] ?? sort, sort)))
    try {
      this.workspace = await libraryWorkspace()
    } catch (error) {
      this.errorTarget.textContent = error.message
      this.errorTarget.hidden = false
      return
    }
    this.render()
  }

  render() {
    if (!this.workspace) return
    const books = arrangeLibrary(this.workspace.library.list(), { sort: this.sortTarget.value || "lastPlayed", query: this.searchTarget.value })
    this.emptyTarget.hidden = books.length > 0
    this.listTarget.replaceChildren(...books.map(book => {
      const row = this.rowTarget.content.firstElementChild.cloneNode(true)
      row.dataset.bookId = book.id
      row.querySelector("[data-field=title]").textContent = book.title
      row.querySelector("[data-field=author]").textContent = book.author ?? ""
      return row
    }))
  }

  bookId(event) { return event.currentTarget.closest("[data-book-id]").dataset.bookId }

  async open(event) {
    const id = this.bookId(event)
    const file = await this.workspace.books.open(id)
    if (file) this.dispatch("open", { detail: { id, file } })
    this.render()
  }

  async remove(event) {
    await this.workspace.books.remove(this.bookId(event))
    this.render()
  }
}
