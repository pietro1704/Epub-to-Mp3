// The web library's book metadata (title, author, tags, when added/opened/played). Book bytes are not
// stored here; entries feed arrangeLibrary() for the iPhone-style sort and search.
const KEY = "epub-to-mp3:library:v1"

// Entries saved before 2026-12-06 kept one activityAt for re-adding, opening and playing. A re-add
// is not a read, so it only keeps the book's place by its added date and never becomes a play date.
function fromStored({ activityAt, ...book }) {
  const entry = { tags: [], ...book }
  if (Number.isFinite(activityAt) && activityAt > entry.addedAt && activityAt !== entry.lastOpenedAt) entry.addedAt = activityAt
  return entry
}

export class LibraryStore {
  constructor(storage, now = Date.now) {
    this.storage = storage
    this.now = now
    this.books = this.load()
  }

  list() { return this.books.map(book => ({ ...book, tags: [ ...book.tags ] })) }

  add({ id, title, author = "", fileName }) {
    const metadata = { title, author, ...(fileName ? { fileName } : {}) }
    const existing = this.find(id)
    if (existing) {
      // Adding a book again moves it first by its added date; it was not opened, so it gets no read date.
      Object.assign(existing, metadata, { addedAt: this.now() })
      this.save()
      return { ...existing }
    }
    const book = { id, ...metadata, tags: [], addedAt: this.now() }
    this.books.push(book)
    this.save()
    return { ...book }
  }

  markOpened(id) { this.touch(id, book => { book.lastOpenedAt = this.now() }) }
  markPlayed(id) { this.touch(id, book => { book.lastPlayedAt = this.now() }) }

  setTags(id, tags) {
    this.touch(id, book => { book.tags = [ ...new Set(tags.map(tag => String(tag).trim()).filter(Boolean)) ] })
  }

  remove(id) {
    this.books = this.books.filter(book => book.id !== id)
    this.save()
  }

  find(id) { return this.books.find(book => book.id === id) }

  touch(id, change) {
    const book = this.find(id)
    if (!book) return
    change(book)
    this.save()
  }

  load() {
    try {
      const parsed = JSON.parse(this.storage?.getItem(KEY) ?? "[]")
      return Array.isArray(parsed) ? parsed.filter(book => book && typeof book.id === "string").map(fromStored) : []
    } catch { return [] }
  }

  save() {
    try { this.storage?.setItem(KEY, JSON.stringify(this.books)) } catch { /* The library stays in memory. */ }
  }
}
