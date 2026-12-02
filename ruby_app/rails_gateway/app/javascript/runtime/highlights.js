// The reader's own highlights and notes, as on iPhone (highlight, remove highlight, add note).
// Ranges are character offsets in the chapter text; everything persists per book.
export class Highlights {
  constructor(storage, bookId) {
    this.storage = storage
    this.key = `epub-to-mp3:highlights:${bookId}`
    this.items = this.load()
  }

  list(chapter) {
    return this.items.filter(item => item.chapter === chapter).sort((a, b) => a.start - b.start)
  }

  add(chapter, start, end) {
    if (!Number.isInteger(start) || !Number.isInteger(end) || start < 0 || end <= start) return null
    const existing = this.items.find(item => item.chapter === chapter && item.start === start && item.end === end)
    if (existing) return existing
    const item = { id: `${Date.now().toString(36)}-${this.items.length}-${Math.random().toString(36).slice(2, 6)}`, chapter, start, end, note: "" }
    this.items.push(item)
    this.save()
    return item
  }

  remove(id) {
    this.items = this.items.filter(item => item.id !== id)
    this.save()
  }

  setNote(id, note) {
    const item = this.items.find(entry => entry.id === id)
    if (!item) return
    item.note = String(note ?? "").trim()
    this.save()
  }

  load() {
    try {
      const parsed = JSON.parse(this.storage?.getItem(this.key) ?? "[]")
      return Array.isArray(parsed) ? parsed.filter(item => item && typeof item.id === "string") : []
    } catch { return [] }
  }

  save() {
    try { this.storage?.setItem(this.key, JSON.stringify(this.items)) } catch { /* Highlights stay in memory. */ }
  }
}

/** The highlight a selection overlaps (the first), or null: it decides Remove/Note versus Highlight. */
export const highlightFor = (list, range) =>
  range ? list.find(item => item.start < range.end && range.start < item.end) ?? null : null
