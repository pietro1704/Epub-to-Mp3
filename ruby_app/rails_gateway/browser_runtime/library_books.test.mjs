import assert from "node:assert/strict"
import test from "node:test"
import { LibraryBooks } from "../app/javascript/runtime/library_books.js"
import { LibraryStore } from "../app/javascript/runtime/library_store.js"

// WEB-LIBRARY-16E: library entries and their stored bytes stay in step; "clear downloads" frees bytes only.
const files = () => {
  const map = new Map()
  return { map, write: async (id, blob) => { map.set(id, blob) }, read: async id => map.get(id) ?? null,
    remove: async id => { map.delete(id) }, ids: async () => [ ...map.keys() ], clear: async () => { map.clear() } }
}
const setup = () => { const f = files(); const library = new LibraryStore(null, () => 1); return { f, library, books: new LibraryBooks(f, library) } }
const file = (name, size = 10) => ({ name, size })

test("importing stores the bytes and lists the book", async () => {
  const { f, library, books } = setup()
  const book = await books.importBook(file("a.epub"), { id: "a", title: "A", author: "X" })
  assert.equal(book.id, "a")
  assert.equal(f.map.has("a"), true)
  assert.deepEqual(library.list().map(entry => entry.title), [ "A" ])
})

test("a failed write (no space) leaves no library entry behind", async () => {
  const { f, library, books } = setup()
  f.write = async () => { throw new Error("full") }
  await assert.rejects(() => books.importBook(file("a.epub"), { id: "a", title: "A" }), /full/)
  assert.equal(library.list().length, 0)
})

test("opening returns the bytes and marks the book opened", async () => {
  const { library, books } = setup()
  await books.importBook(file("a.epub"), { id: "a", title: "A" })
  const opened = await books.open("a")
  assert.equal(opened.name, "a.epub")
  assert.equal(library.list()[0].lastOpenedAt, 1)
  assert.equal(await books.open("missing"), null)
})

test("removing deletes both the entry and the bytes", async () => {
  const { f, library, books } = setup()
  await books.importBook(file("a.epub"), { id: "a", title: "A" })
  await books.remove("a")
  assert.equal(f.map.size, 0)
  assert.equal(library.list().length, 0)
})

test("clearing downloads frees every file but keeps the library entries", async () => {
  const { f, library, books } = setup()
  await books.importBook(file("a.epub", 5), { id: "a", title: "A" })
  await books.importBook(file("b.epub", 7), { id: "b", title: "B" })
  assert.equal(await books.clearDownloads(), 12)
  assert.equal(f.map.size, 0)
  assert.equal(library.list().length, 2)
  assert.equal(await books.hasFile("a"), false)
})
