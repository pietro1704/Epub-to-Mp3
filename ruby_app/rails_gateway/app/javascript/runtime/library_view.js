// Library ordering and search, mirroring the iPhone/Flutter library.
export const SORTS = [ "lastPlayed", "lastOpened", "title", "dateAdded" ]

const fold = value => String(value ?? "").normalize("NFD").replace(/\p{M}/gu, "").toLowerCase()
// The latest of added, opened and played (activityAt); mirrors converter_core::library_order.
const recencyAt = book => Math.max(book.addedAt, book.lastOpenedAt ?? -Infinity, book.activityAt ?? -Infinity)
const byRecentActivity = (a, b) => recencyAt(b) - recencyAt(a) || b.addedAt - a.addedAt
const COMPARE = {
  lastPlayed: byRecentActivity,
  lastOpened: (a, b) => (b.lastOpenedAt ?? b.addedAt) - (a.lastOpenedAt ?? a.addedAt),
  title: (a, b) => fold(a.title).localeCompare(fold(b.title)) || a.title.toLowerCase().localeCompare(b.title.toLowerCase()),
  dateAdded: (a, b) => b.addedAt - a.addedAt,
}

export function arrangeLibrary(books, { sort = "lastPlayed", query = "", tag = null } = {}) {
  const needle = fold(query).trim()
  const matching = books.filter(book => {
    if (tag && !(book.tags ?? []).includes(tag)) return false
    if (!needle) return true
    return [ book.title, book.author, ...(book.tags ?? []) ].some(field => fold(field).includes(needle))
  })
  return matching.sort(COMPARE[sort] ?? byRecentActivity)
}
