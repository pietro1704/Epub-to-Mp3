import { Controller } from "@hotwired/stimulus"
import { libraryWorkspace } from "runtime/library_workspace"
import { formatBytes } from "runtime/storage_usage"
import { conversionWorkspace } from "runtime/workspace_store"

function storedAudioByBook(books, jobs) {
  const rows = new Map(books.map(book => [ book.id, { book, chapters: new Set(), sizeBytes: 0 } ]))
  for (const job of jobs) {
    const row = rows.get(job.bookId)
    if (!row) continue

    for (const output of job.outputs ?? []) {
      if (!Number.isFinite(output.sizeBytes) || output.sizeBytes <= 0) continue
      row.chapters.add(output.name)
      row.sizeBytes += output.sizeBytes
    }
  }
  return Array.from(rows.values()).filter(row => row.chapters.size)
}

export default class extends Controller {
  static targets = [ "list", "empty", "error", "remove", "removalError" ]
  static values = { chapter: String, chapters: String, remove: String, confirm: String, blocked: String, failed: String }

  connect() { this.refresh() }
  disconnect() { this.load = null }

  async refresh() {
    if (!this.element.open) return

    const load = this.load = {}
    this.element.setAttribute("aria-busy", "true")
    this.errorTarget.hidden = true
    this.emptyTarget.hidden = true
    this.listTarget.replaceChildren()
    try {
      const [{ library }, { client }] = await Promise.all([ libraryWorkspace(), conversionWorkspace() ])
      const jobs = await client.getRecentJobs()
      if (this.load !== load) return

      const locale = document.documentElement.lang || undefined
      const titles = new Intl.Collator(locale, { sensitivity: "base" })
      const rows = storedAudioByBook(library.list(), jobs)
        .sort((left, right) => titles.compare(left.book.title, right.book.title))
      this.listTarget.replaceChildren(...rows.map(row => this.renderRow(row, locale)))
      this.emptyTarget.hidden = rows.length > 0
    } catch {
      if (this.load === load) this.errorTarget.hidden = false
    } finally {
      if (this.load === load) this.element.removeAttribute("aria-busy")
    }
  }

  renderRow({ book, chapters, sizeBytes }, locale) {
    const row = document.createElement("li")
    const title = document.createElement("strong")
    title.textContent = book.title
    const label = chapters.size === 1 ? this.chapterValue : this.chaptersValue
    const chapterCount = label.replace("{count}", new Intl.NumberFormat(locale).format(chapters.size))
    const details = [ book.author?.trim(), chapterCount, formatBytes(sizeBytes) ].filter(Boolean)
    const button = document.createElement("button")
    button.type = "button"
    button.textContent = this.removeValue
    button.setAttribute("data-stored-book-audio-target", "remove")
    button.dataset.action = "stored-book-audio#remove"
    button.dataset.bookId = book.id
    button.dataset.bookTitle = book.title
    button.disabled = Boolean(this.removing)
    row.append(title, " • ", details.join(" • "), " ", button)
    return row
  }

  async remove(event) {
    if (this.removing) return
    const { bookId, bookTitle } = event.currentTarget.dataset
    if (!window.confirm(this.confirmValue.replace("{title}", () => bookTitle))) return

    this.removing = true
    this.removalErrorTarget.hidden = true
    for (const button of this.removeTargets) button.disabled = true
    let message
    try {
      const workspace = await conversionWorkspace()
      if (await workspace.removeStoredBookAudio(bookId) === "busy") message = this.blockedValue
    } catch {
      message = this.failedValue
    } finally {
      this.removing = false
    }
    if (!this.element.isConnected) return
    this.removalErrorTarget.textContent = message ?? ""
    this.removalErrorTarget.hidden = !message
    await this.refresh()
  }
}
