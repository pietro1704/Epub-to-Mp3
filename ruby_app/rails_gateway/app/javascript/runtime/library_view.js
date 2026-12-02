// Library ordering and search, mirroring the iPhone/Flutter library.
export const SORTS = [ "lastPlayed", "lastOpened", "title", "dateAdded" ]

const fold = value => String(value ?? "").normalize("NFD").replace(/\p{M}/gu, "").toLowerCase()
const byRecentActivity = (a, b) => {
  const left = a.activityAt ?? null
  const right = b.activityAt ?? null
  if (left !== null && right !== null && left !== right) return right - left
  if (left !== null && right === null) return -1
  if (left === null && right !== null) return 1
  return b.addedAt - a.addedAt
}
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
