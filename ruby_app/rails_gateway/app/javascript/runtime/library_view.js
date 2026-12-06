// Library ordering and search, mirroring the iPhone/Flutter library.
export const SORTS = [ "lastPlayed", "lastOpened", "title", "dateAdded" ]

const fold = value => String(value ?? "").normalize("NFD").replace(/\p{M}/gu, "").toLowerCase()
const COMPARE = {
  lastOpened: (a, b) => (b.lastOpenedAt ?? b.addedAt) - (a.lastOpenedAt ?? a.addedAt),
  title: (a, b) => fold(a.title).localeCompare(fold(b.title)) || a.title.toLowerCase().localeCompare(b.title.toLowerCase()),
  dateAdded: (a, b) => b.addedAt - a.addedAt,
}

/**
 * converter-core's "Recently read or played" order through the converter-wasm bindings
 * (`library_recent_order_json_v1`): book ids, most recent first. The web keeps no copy of the rule.
 */
export function wasmRecentOrder(wasm) {
  return books => JSON.parse(wasm.library_recent_order_json_v1(JSON.stringify({
    books: books.map(({ id, addedAt, lastOpenedAt, lastPlayedAt }) => ({
      id, addedAt,
      ...(lastOpenedAt === undefined ? {} : { lastOpenedAt }),
      ...(lastPlayedAt === undefined ? {} : { lastPlayedAt }),
    })),
  }))).ids
}

// Without the converter runtime the books keep the order they were given.
const givenOrder = books => books.map(book => book.id)

export function arrangeLibrary(books, { sort = "lastPlayed", query = "", tag = null, recentOrder = givenOrder } = {}) {
  const needle = fold(query).trim()
  const matching = books.filter(book => {
    if (tag && !(book.tags ?? []).includes(tag)) return false
    if (!needle) return true
    return [ book.title, book.author, ...(book.tags ?? []) ].some(field => fold(field).includes(needle))
  })
  const compare = COMPARE[sort]
  if (compare) return matching.sort(compare)
  const byId = new Map(matching.map(book => [ book.id, book ]))
  return recentOrder(matching).map(id => byId.get(id)).filter(Boolean)
}
