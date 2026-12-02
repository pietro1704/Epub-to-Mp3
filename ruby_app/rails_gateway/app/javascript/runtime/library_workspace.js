import { LibraryBooks } from "runtime/library_books"
import { LibraryStore } from "runtime/library_store"
import { browserBackends, createBookFiles } from "runtime/book_files"

let shared
/** The browser's library: metadata in localStorage, book bytes in OPFS (IndexedDB fallback). */
export function libraryWorkspace() {
  shared ??= createBookFiles(browserBackends()).then(files => {
    const library = new LibraryStore(globalThis.localStorage)
    return { library, books: new LibraryBooks(files, library), files }
  })
  return shared
}
