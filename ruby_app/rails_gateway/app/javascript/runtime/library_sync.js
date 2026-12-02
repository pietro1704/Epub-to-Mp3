// Imports every book that finishes inspection in the picker queue into the library, once.
export function syncQueueToLibrary(queue, books, { onImported, onError } = {}) {
  const seen = new Set()
  return queue.subscribe(snapshot => {
    for (const book of snapshot) {
      if (book.status !== "ready" || seen.has(book.id)) continue
      seen.add(book.id)
      const meta = { id: book.id, title: book.document?.bookTitle || book.file.name, author: book.document?.bookAuthor ?? "" }
      books.importBook(book.file, meta).then(() => onImported?.(book.id), error => onError?.(book.id, error))
    }
  })
}
