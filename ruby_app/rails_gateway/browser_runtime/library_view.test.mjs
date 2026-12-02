import assert from "node:assert/strict"
import test from "node:test"
import { SORTS, arrangeLibrary } from "../app/javascript/runtime/library_view.js"

// WEB-LIBRARY-16E: the same library ordering and search as the iPhone/Flutter library.
const book = (id, title, extra = {}) => ({ id, title, author: "", tags: [], addedAt: 1, ...extra })
const ids = books => books.map(entry => entry.id)

test("the four iPhone sorts exist, recent activity first", () => {
  assert.deepEqual(SORTS, [ "lastPlayed", "lastOpened", "title", "dateAdded" ])
})

test("recently read or played: latest activity first, untouched books follow newest added first", () => {
  const books = [
    book("old", "A", { addedAt: 1 }), book("played", "B", { addedAt: 2, activityAt: 50 }),
    book("new", "C", { addedAt: 9 }), book("opened", "D", { addedAt: 3, activityAt: 80 }),
  ]
  assert.deepEqual(ids(arrangeLibrary(books, { sort: "lastPlayed" })), [ "opened", "played", "new", "old" ])
})

test("last opened falls back to the date added", () => {
  const books = [ book("a", "A", { addedAt: 10 }), book("b", "B", { addedAt: 1, lastOpenedAt: 20 }), book("c", "C", { addedAt: 5 }) ]
  assert.deepEqual(ids(arrangeLibrary(books, { sort: "lastOpened" })), [ "b", "a", "c" ])
})

test("title sort ignores case and accents", () => {
  const books = [ book("z", "zebra"), book("e", "Émile"), book("a", "apple"), book("b", "Banana") ]
  assert.deepEqual(ids(arrangeLibrary(books, { sort: "title" })), [ "a", "b", "e", "z" ])
})

test("date added is newest first", () => {
  const books = [ book("a", "A", { addedAt: 1 }), book("b", "B", { addedAt: 3 }), book("c", "C", { addedAt: 2 }) ]
  assert.deepEqual(ids(arrangeLibrary(books, { sort: "dateAdded" })), [ "b", "c", "a" ])
})

test("search matches title, author or tag, case-insensitively, and trims", () => {
  const books = [ book("t", "Dom Casmurro"), book("a", "X", { author: "Machado de Assis" }), book("g", "Y", { tags: [ "Clássico" ] }), book("n", "Other") ]
  assert.deepEqual(ids(arrangeLibrary(books, { sort: "title", query: "  CASMURRO " })), [ "t" ])
  assert.deepEqual(ids(arrangeLibrary(books, { sort: "title", query: "machado" })), [ "a" ])
  assert.deepEqual(ids(arrangeLibrary(books, { sort: "title", query: "clássico" })), [ "g" ])
  assert.equal(arrangeLibrary(books, { sort: "title", query: "   " }).length, 4)
})

test("a tag filter narrows the list and the input is not mutated", () => {
  const books = [ book("a", "B", { tags: [ "x" ] }), book("b", "A", { tags: [ "x", "y" ] }), book("c", "C") ]
  assert.deepEqual(ids(arrangeLibrary(books, { sort: "title", tag: "x" })), [ "b", "a" ])
  assert.deepEqual(ids(books), [ "a", "b", "c" ])
})

test("an unknown sort uses recent activity", () => {
  const books = [ book("a", "A", { addedAt: 1 }), book("b", "B", { addedAt: 2 }) ]
  assert.deepEqual(ids(arrangeLibrary(books, { sort: "nope" })), [ "b", "a" ])
})
