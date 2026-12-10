import assert from "node:assert/strict"
import test from "node:test"
import {
  chapterRangeChange, chapterRangeFromText, chapterRangeLabels, chapterRangeText, chapterRangeView,
} from "../app/javascript/runtime/chapter_range_picker.js"
import { selectChapters } from "../app/javascript/runtime/conversion_client.js"

// CONVERT-CHAPTER-RANGE-PICKER: a print-dialog style "All chapters / Range" choice with From and
// To lists of the book's chapters, filling the same text the chapters field uses, both ways.
const chapters = [
  { index: "1", name: "Introdução", text: "a" },
  { index: "2", name: "Mercado", text: "b" },
  { index: "2.1", name: "Frutas", text: "c" },
  { index: "2.2", name: "Pães", text: "d" },
  { index: "3", name: "Conclusão", text: "e" },
]
const book = { status: "ready", document: { chapters } }

test("labels carry the Rust chapter index, nested levels included", () => {
  assert.deepEqual(
    chapterRangeLabels([ { index: "1", name: "Introdução" }, { index: "2.1", name: "Frutas" }, { index: "", name: "Sem número" }, { index: "4" } ]),
    [ "1 Introdução", "2.1 Frutas", "3 Sem número", "4" ],
  )
})

test("field text and picker positions convert both ways", () => {
  assert.deepEqual(chapterRangeFromText("", 5), { all: true, from: null, to: null })
  assert.deepEqual(chapterRangeFromText(" 2-4 ", 5), { all: false, from: 1, to: 3 })
  assert.deepEqual(chapterRangeFromText("3", 5), { all: false, from: 2, to: 2 })
  for (const invalid of [ "0", "4-9", "3-1", "x", "1-2-3" ])
    assert.deepEqual(chapterRangeFromText(invalid, 5), { all: false, from: null, to: null }, invalid)
  assert.equal(chapterRangeText(1, 3), "2-4")
  assert.equal(chapterRangeText(2, 2), "3")
})

test("the text the picker writes selects exactly the picked chapters", () => {
  const picked = selectChapters(chapters, chapterRangeText(2, 3, chapters))
  assert.deepEqual(picked.map(chapter => chapter.name), [ "Frutas", "Pães" ])
})

test("Range starts as the whole book and All chapters clears the field", () => {
  assert.equal(chapterRangeChange("", 5, { all: false }), "1-5")
  assert.equal(chapterRangeChange("2-3", 5, { all: true }), "")
})

test("From and To fill the field, and To never ends up before From", () => {
  assert.equal(chapterRangeChange("1-5", 5, { from: 1 }), "2-5")
  assert.equal(chapterRangeChange("2-5", 5, { to: 3 }), "2-4")
  assert.equal(chapterRangeChange("2-3", 5, { from: 4 }), "5", "a From past To moves To along")
  assert.equal(chapterRangeChange("4-5", 5, { to: 1 }), "2", "a To before From is never written")
  const view = chapterRangeView("2.1-3", [ book ])
  assert.deepEqual(view.options.map(option => option.toDisabled), [ true, true, false, false, false ])
})

test("typing in the field moves the picker", () => {
  const view = chapterRangeView("2.1-2.2", [ book ])
  assert.equal(view.all, false)
  assert.equal(view.from, 2)
  assert.equal(view.to, 3)
  assert.equal(view.listsEnabled, true)
  assert.equal(view.options[view.from].label, "2.1 Frutas")
  assert.equal(chapterRangeView("", [ book ]).listsEnabled, false)
})

test("the picker is disabled until one ready book is chosen", () => {
  assert.equal(chapterRangeView("", []).enabled, false)
  assert.equal(chapterRangeView("", [ { status: "inspecting" } ]).enabled, false)
  assert.equal(chapterRangeView("", [ book, book ]).enabled, false)
  assert.equal(chapterRangeView("", [ book ]).enabled, true)
})

test("book numbering writes 1 for 1 Intro and supports nested 2.1 ranges end to end", () => {
  assert.equal(chapterRangeText(0, 0, chapters), "1")
  assert.equal(chapterRangeText(2, 3, chapters), "2.1-2.2")
  assert.equal(chapterRangeChange("", chapters, { all: false }), "1-3")
  assert.equal(chapterRangeChange("1-3", chapters, { to: 0 }), "1")
  assert.equal(chapterRangeChange("1-3", chapters, { from: 2 }), "2.1-3")
  assert.equal(chapterRangeChange("2.1-3", chapters, { to: 3 }), "2.1-2.2")

  const nested = chapterRangeView("2.1-2.2", [ book ])
  assert.equal(nested.all, false)
  assert.equal(nested.from, 2)
  assert.equal(nested.to, 3)
  assert.equal(nested.options[nested.from].label, "2.1 Frutas")

  assert.deepEqual(selectChapters(chapters, "1").map(c => c.name), [ "Introdução" ])
  assert.deepEqual(selectChapters(chapters, "2.1-2.2").map(c => c.name), [ "Frutas", "Pães" ])
  assert.throws(() => selectChapters(chapters, "0"))
})
