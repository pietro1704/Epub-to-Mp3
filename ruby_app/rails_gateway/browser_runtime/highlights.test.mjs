import assert from "node:assert/strict"
import test from "node:test"
import { Highlights } from "../app/javascript/runtime/highlights.js"

// WEB-HIGHLIGHT-NOTES (iPhone reader.action.highlight / removeHighlight / addNote): a selection becomes a
// persistent highlight per book and chapter, can carry a note, and can be removed.
const memory = (seed = {}) => ({ getItem: key => seed[key] ?? null, setItem: (key, value) => { seed[key] = value } })

test("a highlight is stored per book and chapter in reading order", () => {
  const highlights = new Highlights(memory(), "book-1")
  highlights.add("0", 40, 52)
  highlights.add("0", 5, 12)
  highlights.add("1", 0, 3)
  assert.deepEqual(highlights.list("0").map(({ start, end }) => [ start, end ]), [ [ 5, 12 ], [ 40, 52 ] ])
  assert.equal(highlights.list("1").length, 1)
})

test("highlights survive a reload and stay per book", () => {
  const storage = memory()
  new Highlights(storage, "book-1").add("0", 5, 12)
  assert.equal(new Highlights(storage, "book-1").list("0").length, 1)
  assert.equal(new Highlights(storage, "book-2").list("0").length, 0)
})

test("selecting the same range again does not duplicate it", () => {
  const highlights = new Highlights(memory(), "b")
  const first = highlights.add("0", 5, 12)
  assert.equal(highlights.add("0", 5, 12).id, first.id)
  assert.equal(highlights.list("0").length, 1)
})

test("an empty or reversed range is refused", () => {
  const highlights = new Highlights(memory(), "b")
  assert.equal(highlights.add("0", 7, 7), null)
  assert.equal(highlights.add("0", 9, 3), null)
  assert.equal(highlights.list("0").length, 0)
})

test("a note is attached to and cleared from a highlight", () => {
  const highlights = new Highlights(memory(), "b")
  const { id } = highlights.add("0", 5, 12)
  highlights.setNote(id, "  Check this  ")
  assert.equal(highlights.list("0")[0].note, "Check this")
  highlights.setNote(id, "   ")
  assert.equal(highlights.list("0")[0].note, "")
})

test("removing a highlight removes its note too", () => {
  const storage = memory()
  const highlights = new Highlights(storage, "b")
  const { id } = highlights.add("0", 5, 12)
  highlights.setNote(id, "n")
  highlights.remove(id)
  assert.equal(new Highlights(storage, "b").list("0").length, 0)
})

test("works without storage and ignores corrupt data", () => {
  const highlights = new Highlights(null, "b")
  highlights.add("0", 1, 2)
  assert.equal(highlights.list("0").length, 1)
  assert.equal(new Highlights(memory({ "epub-to-mp3:highlights:b": "{oops" }), "b").list("0").length, 0)
})

import { highlightFor } from "../app/javascript/runtime/highlights.js"

// iPhone shows "Remove highlight" / "Add Note" for a selection inside a highlight, "Highlight" otherwise.
test("a selection overlapping a highlight finds it, otherwise nothing", () => {
  const list = [ { id: "a", start: 5, end: 12 }, { id: "b", start: 40, end: 52 } ]
  assert.equal(highlightFor(list, { start: 6, end: 9 }).id, "a")
  assert.equal(highlightFor(list, { start: 10, end: 20 }).id, "a")
  assert.equal(highlightFor(list, { start: 12, end: 20 }), null)
  assert.equal(highlightFor(list, { start: 0, end: 5 }), null)
  assert.equal(highlightFor(list, null), null)
})
