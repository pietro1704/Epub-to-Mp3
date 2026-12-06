import assert from "node:assert/strict"
import test from "node:test"
import { LibraryStore } from "../app/javascript/runtime/library_store.js"
import { arrangeLibrary } from "../app/javascript/runtime/library_view.js"

// WEB-LIBRARY-16E: books the reader added stay in the library (metadata; bytes live elsewhere).
const memory = (seed = {}) => ({ getItem: key => seed[key] ?? null, setItem: (key, value) => { seed[key] = value } })
const clock = () => { let now = 100; return () => ++now }

test("an added book is listed and survives a reload", () => {
  const storage = memory()
  const store = new LibraryStore(storage, clock())
  const book = store.add({ id: "b1", title: "Dom Casmurro", author: "Machado" })
  assert.equal(book.addedAt, 101)
  assert.deepEqual(new LibraryStore(storage).list().map(entry => entry.id), [ "b1" ])
})

test("adding the same id again keeps one entry and its history", () => {
  const store = new LibraryStore(memory(), clock())
  store.add({ id: "b1", title: "A" })
  store.markOpened("b1")
  store.add({ id: "b1", title: "A (new title)" })
  const [ only, ...rest ] = store.list()
  assert.equal(rest.length, 0)
  assert.equal(only.title, "A (new title)")
  assert.equal(only.addedAt, 101)
  assert.equal(only.lastOpenedAt, 102)
})

test("adding a book again moves it to the front without marking it opened", () => {
  const store = new LibraryStore(memory(), clock())
  store.add({ id: "a", title: "A" })
  store.add({ id: "b", title: "B" })
  store.markOpened("b")
  store.add({ id: "a", title: "A" })
  assert.deepEqual(arrangeLibrary(store.list(), { sort: "lastPlayed" }).map(entry => entry.id), [ "a", "b" ])
  assert.equal(store.list().find(entry => entry.id === "a").lastOpenedAt, undefined)
})

test("opening or playing moves a book to the front of recent activity", () => {
  const store = new LibraryStore(memory(), clock())
  store.add({ id: "a", title: "A" })
  store.add({ id: "b", title: "B" })
  store.markPlayed("a")
  assert.deepEqual(arrangeLibrary(store.list(), { sort: "lastPlayed" }).map(entry => entry.id), [ "a", "b" ])
  store.markOpened("b")
  assert.deepEqual(arrangeLibrary(store.list(), { sort: "lastPlayed" }).map(entry => entry.id), [ "b", "a" ])
  assert.equal(store.list().find(entry => entry.id === "b").lastOpenedAt > 0, true)
})

test("tags are trimmed, deduplicated and kept", () => {
  const store = new LibraryStore(memory(), clock())
  store.add({ id: "a", title: "A" })
  store.setTags("a", [ " fiction ", "fiction", "", "classic" ])
  assert.deepEqual(store.list()[0].tags, [ "fiction", "classic" ])
})

test("removing a book forgets it; unknown ids are ignored", () => {
  const storage = memory()
  const store = new LibraryStore(storage, clock())
  store.add({ id: "a", title: "A" })
  store.markOpened("zzz")
  store.remove("zzz")
  store.remove("a")
  assert.equal(new LibraryStore(storage).list().length, 0)
})

test("works without storage and ignores corrupt data", () => {
  const store = new LibraryStore(null, clock())
  store.add({ id: "a", title: "A" })
  assert.equal(store.list().length, 1)
  assert.equal(new LibraryStore(memory({ "epub-to-mp3:library:v1": "{oops" })).list().length, 0)
})
