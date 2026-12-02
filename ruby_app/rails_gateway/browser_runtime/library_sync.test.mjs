import assert from "node:assert/strict"
import test from "node:test"
import { syncQueueToLibrary } from "../app/javascript/runtime/library_sync.js"

// WEB-LIBRARY-16E: a book that finishes inspection in the picker is imported into the library once.
const fakeQueue = () => {
  const listeners = new Set()
  let books = []
  return { subscribe: l => { listeners.add(l); l(books.map(b => ({ ...b }))); return () => listeners.delete(l) },
    set: next => { books = next; for (const l of listeners) l(books.map(b => ({ ...b }))) } }
}
const ready = (id, title = "T") => ({ id, status: "ready", file: { name: `${id}.epub`, size: 1 }, document: { bookTitle: title, bookAuthor: "Au" } })
const fakeBooks = () => { const calls = []; return { calls, importBook: async (file, meta) => { calls.push({ file, meta }) } } }

test("a ready book is imported with its title and author", async () => {
  const queue = fakeQueue(), books = fakeBooks()
  syncQueueToLibrary(queue, books)
  queue.set([ ready("q1", "Dom Casmurro") ])
  await new Promise(r => setTimeout(r))
  assert.equal(books.calls.length, 1)
  assert.deepEqual(books.calls[0].meta, { id: "q1", title: "Dom Casmurro", author: "Au" })
})

test("books still inspecting or failed are not imported, and the file name is the title fallback", async () => {
  const queue = fakeQueue(), books = fakeBooks()
  syncQueueToLibrary(queue, books)
  queue.set([ { id: "a", status: "inspecting", file: { name: "a.epub" } }, { id: "b", status: "error", file: { name: "b.epub" } }, { ...ready("c"), document: {} } ])
  await new Promise(r => setTimeout(r))
  assert.deepEqual(books.calls.map(c => c.meta), [ { id: "c", title: "c.epub", author: "" } ])
})

test("the same book is imported once however often the queue changes", async () => {
  const queue = fakeQueue(), books = fakeBooks()
  syncQueueToLibrary(queue, books)
  queue.set([ ready("q1") ]); queue.set([ ready("q1"), ready("q2") ]); queue.set([ ready("q1"), ready("q2") ])
  await new Promise(r => setTimeout(r))
  assert.deepEqual(books.calls.map(c => c.meta.id), [ "q1", "q2" ])
})

test("onImported fires after a successful import and a failure is reported, not thrown", async () => {
  const queue = fakeQueue(), seen = [], failures = []
  const books = { importBook: async (file, meta) => { if (meta.id === "bad") throw new Error("full"); seen.push(meta.id) } }
  syncQueueToLibrary(queue, books, { onImported: id => seen.push(`done:${id}`), onError: (id, error) => failures.push([ id, error.message ]) })
  queue.set([ ready("ok"), ready("bad") ])
  await new Promise(r => setTimeout(r))
  assert.deepEqual(seen, [ "ok", "done:ok" ])
  assert.deepEqual(failures, [ [ "bad", "full" ] ])
})
