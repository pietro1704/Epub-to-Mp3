import assert from "node:assert/strict"
import test from "node:test"
import {
  chapterRangeChange, chapterRangeFromText, chapterRangeLabels, chapterRangeText, chapterRangeView,
} from "../app/javascript/runtime/chapter_range_picker.js"
import { selectChapters } from "../app/javascript/runtime/conversion_client.js"
import { loadTestWasm, withoutWasm } from "./converter_wasm_for_tests.mjs"

// The picker owns no range rule of its own: every test below runs the real converter-core rule.
const wasm = withoutWasm ? null : await loadTestWasm()
const rule = wasm && ((request) => JSON.parse(wasm.chapter_range_json_v1(JSON.stringify(request))))
const o = { rule }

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

test("labels carry the Rust chapter index, nested levels included", { skip: withoutWasm }, () => {
  assert.deepEqual(
    chapterRangeLabels([ { index: "1", name: "Introdução" }, { index: "2.1", name: "Frutas" }, { index: "", name: "Sem número" }, { index: "4" } ], o),
    [ "1 Introdução", "2.1 Frutas", "3 Sem número", "4" ],
  )
})

test("field text and picker positions convert both ways", { skip: withoutWasm }, () => {
  assert.deepEqual(chapterRangeFromText("", 5, o), { all: true, from: null, to: null })
  assert.deepEqual(chapterRangeFromText(" 2-4 ", 5, o), { all: false, from: 1, to: 3 })
  assert.deepEqual(chapterRangeFromText("3", 5, o), { all: false, from: 2, to: 2 })
  for (const invalid of [ "0", "4-9", "3-1", "x", "1-2-3" ])
    assert.deepEqual(chapterRangeFromText(invalid, 5, o), { all: false, from: null, to: null }, invalid)
  assert.equal(chapterRangeText(1, 3, o), "2-4")
  assert.equal(chapterRangeText(2, 2, o), "3")
})

test("the text the picker writes selects exactly the picked chapters", { skip: withoutWasm }, () => {
  const picked = selectChapters(chapters, chapterRangeText(2, 3, chapters, o), o)
  assert.deepEqual(picked.map(chapter => chapter.name), [ "Frutas", "Pães" ])
})

test("Range starts as the whole book and All chapters clears the field", { skip: withoutWasm }, () => {
  assert.equal(chapterRangeChange("", 5, { all: false }, o), "1-5")
  assert.equal(chapterRangeChange("2-3", 5, { all: true }, o), "")
})

test("From and To fill the field, and To never ends up before From", { skip: withoutWasm }, () => {
  assert.equal(chapterRangeChange("1-5", 5, { from: 1 }, o), "2-5")
  assert.equal(chapterRangeChange("2-5", 5, { to: 3 }, o), "2-4")
  assert.equal(chapterRangeChange("2-3", 5, { from: 4 }, o), "5", "a From past To moves To along")
  assert.equal(chapterRangeChange("4-5", 5, { to: 1 }, o), "2", "a To before From is never written")
  const view = chapterRangeView("2.1-3", [ book ], o)
  assert.deepEqual(view.options.map(option => option.toDisabled), [ true, true, false, false, false ])
})

test("typing in the field moves the picker", { skip: withoutWasm }, () => {
  const view = chapterRangeView("2.1-2.2", [ book ], o)
  assert.equal(view.all, false)
  assert.equal(view.from, 2)
  assert.equal(view.to, 3)
  assert.equal(view.listsEnabled, true)
  assert.equal(view.options[view.from].label, "2.1 Frutas")
  assert.equal(chapterRangeView("", [ book ], o).listsEnabled, false)
})

test("the picker is disabled until one ready book is chosen", { skip: withoutWasm }, () => {
  assert.equal(chapterRangeView("", [], o).enabled, false)
  assert.equal(chapterRangeView("", [ { status: "inspecting" } ], o).enabled, false)
  assert.equal(chapterRangeView("", [ book, book ], o).enabled, false)
  assert.equal(chapterRangeView("", [ book ], o).enabled, true)
})

test("book numbering writes 1 for 1 Intro and supports nested 2.1 ranges end to end", { skip: withoutWasm }, () => {
  assert.equal(chapterRangeText(0, 0, chapters, o), "1")
  assert.equal(chapterRangeText(2, 3, chapters, o), "2.1-2.2")
  assert.equal(chapterRangeChange("", chapters, { all: false }, o), "1-3")
  assert.equal(chapterRangeChange("1-3", chapters, { to: 0 }, o), "1")
  assert.equal(chapterRangeChange("1-3", chapters, { from: 2 }, o), "2.1-3")
  assert.equal(chapterRangeChange("2.1-3", chapters, { to: 3 }, o), "2.1-2.2")

  const nested = chapterRangeView("2.1-2.2", [ book ], o)
  assert.equal(nested.all, false)
  assert.equal(nested.from, 2)
  assert.equal(nested.to, 3)
  assert.equal(nested.options[nested.from].label, "2.1 Frutas")

  assert.deepEqual(selectChapters(chapters, "1", o).map(c => c.name), [ "Introdução" ])
  assert.deepEqual(selectChapters(chapters, "2.1-2.2", o).map(c => c.name), [ "Frutas", "Pães" ])
  assert.throws(() => selectChapters(chapters, "0", o))
})

test("a typed range is read by the Rust rule: nested, zero and unknown indexes", { skip: withoutWasm }, () => {
  assert.deepEqual(chapterRangeFromText("2.1", chapters, o), { all: false, from: 2, to: 2 })
  assert.deepEqual(chapterRangeFromText("0", chapters, o), { all: false, from: null, to: null })
  assert.deepEqual(chapterRangeFromText("9.9", chapters, o), { all: false, from: null, to: null })
})

test("without the runtime rule the picker reads no typed range and invents no labels", () => {
  assert.deepEqual(chapterRangeFromText("2.1", chapters), { all: false, from: null, to: null })
  assert.deepEqual(chapterRangeFromText("", chapters), { all: true, from: null, to: null })
  assert.deepEqual(chapterRangeLabels([ { index: "2.1", name: "Frutas" } ]), [ "1" ])
})
