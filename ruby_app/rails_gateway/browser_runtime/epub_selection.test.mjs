import assert from "node:assert/strict"
import test from "node:test"
import { selectionTarget } from "../app/javascript/runtime/epub_selection.js"

// WEB-PLAY-FROM-HERE (iPhone "Play from here" on a text selection): the narration must start at the
// selected words, as a code-point offset into the whitespace-collapsed chapter text.
const text = "It was dark.  The dog barked.\nThe cat slept. The dog barked again. 🐕 The end."

test("a selection starts the narration at its first word", () => {
  const target = selectionTarget(text, { before: "It was dark. The dog barked. The cat slept. ", selected: "The dog barked again." })
  assert.equal(target.textOffset, Array.from("It was dark. The dog barked. The cat slept. ").length)
  assert.ok(target.pageText.startsWith("The dog barked again."))
})

test("a phrase repeated in the chapter is told apart by the text before it", () => {
  const first = selectionTarget(text, { before: "It was dark. ", selected: "The dog barked." })
  const second = selectionTarget(text, { before: "It was dark. The dog barked. The cat slept. ", selected: "The dog" })
  assert.equal(first.textOffset, Array.from("It was dark. ").length)
  assert.equal(second.textOffset, Array.from("It was dark. The dog barked. The cat slept. ").length)
})

test("offsets count code points, not UTF-16 units", () => {
  const target = selectionTarget(text, { before: "It was dark. The dog barked. The cat slept. The dog barked again. 🐕 ", selected: "The end." })
  assert.equal(target.textOffset, Array.from("It was dark. The dog barked. The cat slept. The dog barked again. 🐕 ").length)
})

test("a selection that is not in the chapter offers nothing", () => {
  assert.equal(selectionTarget(text, { before: "", selected: "Nowhere to be found" }), null)
  assert.equal(selectionTarget(text, { before: "", selected: "   " }), null)
})
