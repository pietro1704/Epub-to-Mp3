// Opens a stored library book in the reader. The book joins the picker queue under its library id
// (once), so the reader's lifetime rules and the library's import dedupe both keep working.
export async function openLibraryBook({ books, queue, session }, id) {
  const file = await books.open(id)
  if (!file) return false
  if (!queue.snapshot().some(book => book.id === id)) queue.add([ file ], { ids: [ id ] })
  await queue.readyBooks()
  const book = queue.snapshot().find(entry => entry.id === id)
  if (book?.status !== "ready") return false
  await session.open(book)
  return true
}
