import test from "node:test"
import assert from "node:assert/strict"
import { PdfListening } from "../app/javascript/runtime/pdf_listening.js"

// The converter applies the offset to the chapter text with ASCII whitespace collapsed and
// trimmed (converter_core::text::normalise_whitespace), not to the text Rust inspected.
const collapsed = text => text.replace(/[ \t\n\r\f\v]+/g, " ").replace(/^ | $/g, "")

test("the offset of a touched word counts the text as the converter reads it", () => {
  const text = "\n\n  The first line ends here.\nThe second\r\n\r\nline.  Then   a keeper whispered marigold\nbefore the night ended."
  const items = [ "The first line ends here.", "The second", "line.  Then   a keeper whispered marigold", "before the night ended." ]
  const listening = new PdfListening()
  listening.setPageText(1, items)
  for (const [ item, word ] of [ [ 0, "The" ], [ 2, "marigold" ], [ 3, "night" ] ]) {
    const target = listening.wordTarget([ { index: "1", sourcePath: "page-1", text } ], 1, item, items[item].indexOf(word) + 1)
    const heard = Array.from(collapsed(text)).slice(target.textOffset).join("")
    assert.ok(heard.startsWith(word), `${word}: ${heard}`)
  }
})
