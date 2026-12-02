import assert from "node:assert/strict"
import test from "node:test"
import { domSegments, selectionRange } from "../app/javascript/runtime/highlight_range.js"

// WEB-HIGHLIGHT-NOTES: a selection becomes a {start,end} range on the collapsed chapter text (the same
// axis as "Play from here"), and a stored range maps back onto the DOM text nodes to be painted.
const chapter = "First line.\n\n  Second   line with words.  Third."

test("the range covers exactly the selected words", () => {
  const range = selectionRange(chapter, { before: "First line. ", selected: "Second line" })
  const spoken = "First line. Second line with words. Third."
  assert.equal(spoken.slice(range.start, range.end), "Second line")
})

test("a repeated phrase uses the text before the selection", () => {
  const text = "echo one. echo two. echo three."
  const range = selectionRange(text, { before: "echo one. echo two. ", selected: "echo" })
  assert.equal(range.start, 20)
  assert.equal(range.end, 24)
})

test("an empty or unfound selection gives no range", () => {
  assert.equal(selectionRange(chapter, { before: "", selected: "   " }), null)
  assert.equal(selectionRange(chapter, { before: "", selected: "absent words" }), null)
})

test("a range maps onto the DOM text nodes, across nodes and collapsed whitespace", () => {
  const nodes = [ "First line.\n\n  Sec", "ond   line with", " words.  Third." ]
  // collapsed: "First line. Second line with words. Third."  ->  "Second line" is [12, 23)
  const painted = domSegments(nodes, 12, 23).map(({ node, from, to }) => nodes[node].slice(from, to))
  assert.equal(painted.join(""), "Second   line")
})

test("a range inside one node maps to that node only", () => {
  const segments = domSegments([ "Hello brave world" ], 6, 11)
  assert.deepEqual(segments, [ { node: 0, from: 6, to: 11 } ])
})

test("a range past the text maps to nothing", () => {
  assert.deepEqual(domSegments([ "short" ], 50, 60), [])
})

// The Rust reader paints highlights from [start, end) in UTF-16 units of the raw chapter text, whose
// block separators are "\n" that never appear in the DOM selection.
import { chapterRange } from "../app/javascript/runtime/highlight_range.js"

test("a selection maps to UTF-16 units of the raw chapter text, across separators and emoji", () => {
  const raw = "😀 Title\n\nSecond   line\nwith words."
  const range = chapterRange(raw, { before: "😀 Title ", selected: "Second line with" })
  const units = Array.from({ length: raw.length }, (_, i) => raw[i])
  assert.equal(units.slice(range.start, range.end).join(""), "Second   line\nwith")
})

test("a repeated word is placed by the text before the selection", () => {
  const raw = "go\ngo\ngo"
  assert.deepEqual(chapterRange(raw, { before: "go go ", selected: "go" }), { start: 6, end: 8 })
})

test("nothing selected or not found gives no range", () => {
  assert.equal(chapterRange("abc", { before: "", selected: " " }), null)
  assert.equal(chapterRange("abc", { before: "", selected: "zzz" }), null)
})
