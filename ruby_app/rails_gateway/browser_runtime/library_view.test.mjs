import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import test from "node:test"
import { SORTS, arrangeLibrary, wasmRecentOrder } from "../app/javascript/runtime/library_view.js"
import { loadTestWasm, withoutWasm } from "./converter_wasm_for_tests.mjs"

// WEB-LIBRARY-16E: the same library ordering and search as the iPhone/Flutter library.
const book = (id, title, extra = {}) => ({ id, title, author: "", tags: [], addedAt: 1, ...extra })
const ids = books => books.map(entry => entry.id)

test("the four iPhone sorts exist, recent activity first", () => {
  assert.deepEqual(SORTS, [ "lastPlayed", "lastOpened", "title", "dateAdded" ])
})

test("recently read or played: the latest of added, opened or played first", { skip: withoutWasm }, async () => {
  const recentOrder = wasmRecentOrder(await loadTestWasm())
  const books = [
    book("old", "A", { addedAt: 1 }), book("played", "B", { addedAt: 2, lastPlayedAt: 50 }),
    book("new", "C", { addedAt: 9 }), book("opened", "D", { addedAt: 3, lastOpenedAt: 80 }),
  ]
  assert.deepEqual(ids(arrangeLibrary(books, { sort: "lastPlayed", recentOrder })), [ "opened", "played", "new", "old" ])
})

// LIB-RECENT-ADDED-FIRST (Pietro 2026-12-06): adding a book puts it first in recently read or played.
test("a book just added sorts before books read or played earlier", { skip: withoutWasm }, async () => {
  const recentOrder = wasmRecentOrder(await loadTestWasm())
  const books = [
    book("played", "A", { addedAt: 1, lastOpenedAt: 20, lastPlayedAt: 40 }),
    book("read", "B", { addedAt: 2, lastOpenedAt: 30 }),
    book("added", "C", { addedAt: 90 }),
  ]
  assert.deepEqual(ids(arrangeLibrary(books, { sort: "lastPlayed", recentOrder })), [ "added", "played", "read" ])
  assert.deepEqual(ids(arrangeLibrary(books, { recentOrder })), [ "added", "played", "read" ], "the default sort is the same")
})

test("without the converter runtime the recent sort keeps the given order", () => {
  const books = [ book("a", "A", { addedAt: 1 }), book("b", "B", { addedAt: 2, lastOpenedAt: 9 }) ]
  assert.deepEqual(ids(arrangeLibrary(books)), [ "a", "b" ])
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

test("an unknown sort uses recent activity", { skip: withoutWasm }, async () => {
  const recentOrder = wasmRecentOrder(await loadTestWasm())
  const books = [ book("a", "A", { addedAt: 1 }), book("b", "B", { addedAt: 2 }) ]
  assert.deepEqual(ids(arrangeLibrary(books, { sort: "nope", recentOrder })), [ "b", "a" ])
})

test("the web library sends converter-core its own contract case", { skip: withoutWasm }, async () => {
  const recentOrder = wasmRecentOrder(await loadTestWasm())
  for (const name of [ "library_new_book_first.json", "library_readded_never_opened.json" ]) {
    const contract = JSON.parse(readFileSync(new URL(`../../../crates/converter-core/tests/contracts/${name}`, import.meta.url), "utf8"))
    const books = contract.input.books.map(entry => book(entry.id, entry.id, entry))
    assert.deepEqual(ids(arrangeLibrary(books, { recentOrder })), contract.expected.ids, name)
  }
})
