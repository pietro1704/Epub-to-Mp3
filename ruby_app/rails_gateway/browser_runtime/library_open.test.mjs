import assert from "node:assert/strict"
import test from "node:test"
import { BookQueue } from "../app/javascript/runtime/book_queue.js"
import { openLibraryBook } from "../app/javascript/runtime/library_open.js"

// WEB-LIBRARY-16E: "Open" in the library loads the stored book into the reader under its library id.
const file = name => ({ name, size: 1 })
const setup = (stored = { a: file("a.epub") }) => {
  const queue = new BookQueue(async f => ({ bookTitle: f.name, chapters: [] }))
  const opened = []
  const session = { open: async book => { opened.push(book) } }
  const books = { open: async id => stored[id] ?? null }
  return { queue, session, books, opened }
}

test("the queue keeps a requested id for an added file", async () => {
  const queue = new BookQueue(async () => ({ chapters: [] }))
  queue.add([ file("a.epub") ], { ids: [ "lib-1" ] })
  assert.equal(queue.snapshot()[0].id, "lib-1")
  await queue.readyBooks()
})

test("opening reads the stored file, inspects it and opens it in the reader", async () => {
  const { queue, session, books, opened } = setup()
  assert.equal(await openLibraryBook({ books, queue, session }, "a"), true)
  assert.equal(opened.length, 1)
  assert.equal(opened[0].id, "a")
  assert.equal(opened[0].status, "ready")
  assert.equal(opened[0].document.bookTitle, "a.epub")
})

test("a book already in the queue is reused, not added twice", async () => {
  const { queue, session, books, opened } = setup()
  await openLibraryBook({ books, queue, session }, "a")
  await openLibraryBook({ books, queue, session }, "a")
  assert.equal(queue.snapshot().length, 1)
  assert.equal(opened.length, 2)
})

test("a missing file opens nothing", async () => {
  const { queue, session, books, opened } = setup({})
  assert.equal(await openLibraryBook({ books, queue, session }, "gone"), false)
  assert.equal(opened.length, 0)
  assert.equal(queue.snapshot().length, 0)
})

test("a book that fails inspection is not opened", async () => {
  const queue = new BookQueue(async () => { throw new Error("bad epub") })
  const opened = []
  const ok = await openLibraryBook({ books: { open: async () => file("a.epub") }, queue, session: { open: async b => opened.push(b) } }, "a")
  assert.equal(ok, false)
  assert.equal(opened.length, 0)
})
