import assert from "node:assert/strict"
import test from "node:test"
import { chapterFootnotes } from "../app/javascript/runtime/chapter_footnotes.js"

// WEB-FOOTNOTES (iPhone reader.footnotes): the tool exists only for a chapter that has notes, lists
// them in reading order labelled by their reference number, and drops empty bodies.
test("a chapter with notes offers the footnotes tool in order", () => {
  const list = chapterFootnotes({ footnotes: [ { number: "1", text: "The source is cited." }, { number: "[3]", text: "Third note." } ] })
  assert.equal(list.available, true)
  assert.equal(list.empty, false)
  assert.deepEqual(list.entries, [ { label: "1", text: "The source is cited." }, { label: "[3]", text: "Third note." } ])
})

test("a note without a reference number is still listed with a bullet", () => {
  assert.deepEqual(chapterFootnotes({ footnotes: [ { number: null, text: "Loose note." } ] }).entries, [ { label: "•", text: "Loose note." } ])
})

test("a chapter without notes still offers the tool, with the empty state (reader.footnotes.empty)", () => {
  assert.deepEqual(chapterFootnotes({ footnotes: [] }), { available: true, empty: true, entries: [] })
  assert.deepEqual(chapterFootnotes({}), { available: true, empty: true, entries: [] })
})

test("no chapter at all hides the tool", () => {
  assert.deepEqual(chapterFootnotes(null), { available: false, empty: false, entries: [] })
})

test("blank bodies are not listed", () => {
  const list = chapterFootnotes({ footnotes: [ { number: "1", text: "  " }, { number: "2", text: "Kept." } ] })
  assert.deepEqual(list.entries, [ { label: "2", text: "Kept." } ])
})
