import test from "node:test"
import assert from "node:assert/strict"
import { PdfListening } from "../app/javascript/runtime/pdf_listening.js"

// A table is drawn row by row but narrated in another order, so only a short run after
// the touched word matches, and the same run opens an earlier row.
test("a touched word whose phrase repeats starts at the touched occurrence", () => {
  const text = "Index of lamps. Harbour lamp north side lit at dusk. " +
    "The keeper walked the whole quay before the tide turned. " +
    "Harbour lamp north side stays dark until the bell."
  const first = [ "Index of lamps.", "Harbour lamp north side lit at dusk." ]
  const second = [ "before the tide turned.", "Harbour lamp north side", "Table 7", "stays dark until the bell." ]
  const listening = new PdfListening()
  listening.setPageText(1, first)
  listening.setPageText(2, second)
  const chapters = [ { index: 0, sourcePath: "page-1", text } ]
  const target = listening.wordTarget(chapters, 2, 1, 1)
  assert.equal(target.textOffset, text.lastIndexOf("Harbour"))
})
