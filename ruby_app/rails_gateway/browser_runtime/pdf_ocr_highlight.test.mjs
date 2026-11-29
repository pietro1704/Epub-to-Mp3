import assert from "node:assert/strict"
import test from "node:test"
import { paintPdfPassage } from "../app/javascript/runtime/pdf_view.js"
import { wordPositions } from "../app/javascript/runtime/ocr_engine.js"

const word = (text, x0, y0, x1, y1) => ({ text, bbox: { x0, y0, x1, y1 } })
const blocks = [ { paragraphs: [ { lines: [
  { words: [ word("O", 100, 100, 150, 140), word("sino", 200, 100, 400, 140) ] },
  { words: [ word("tocou.", 100, 200, 300, 250) ] },
] } ] } ]

test("each recognised word keeps its range in the page text and its place on the page", () => {
  assert.deepEqual(wordPositions("O sino\ntocou.", blocks, { width: 1000, height: 1000 }), [
    { start: 0, length: 1, x: 0.1, y: 0.86, width: 0.05, height: 0.04 },
    { start: 2, length: 4, x: 0.2, y: 0.86, width: 0.2, height: 0.04 },
    { start: 7, length: 6, x: 0.1, y: 0.75, width: 0.2, height: 0.05 },
  ])
})

// The little of the DOM the painter uses.
function scannedPage() {
  const children = []
  const element = () => {
    const node = { dataset: {}, style: {}, className: "", remove: () => children.splice(children.indexOf(node), 1) }
    return node
  }
  const wrapper = { textDivs: [], append: (...nodes) => children.push(...nodes) }
  const container = {
    querySelector: () => wrapper,
    querySelectorAll: (selector) => children.filter((node) => {
      const mark = /data-([a-z]+)/.exec(selector)[1]
      return mark in node.dataset
    }),
  }
  globalThis.document = { createElement: element }
  return { container, children }
}

test("a passage on a scanned page is drawn as boxes over its words, and cleared", () => {
  const { container, children } = scannedPage()
  const words = wordPositions("O sino\ntocou.", blocks, { width: 1000, height: 1000 })
  const match = [ { page: 1, startItem: 0, startOffset: 2, endItem: 0, endOffset: 13 } ]

  paintPdfPassage(container, match, "found", () => words)
  assert.deepEqual(children.map(({ className, style }) => [ className, style.left, style.top, style.width, style.height ]), [
    [ "reader__pdf-box", "20%", "10%", "20%", "4%" ],
    [ "reader__pdf-box", "10%", "20%", "20%", "5%" ],
  ])
  assert.ok(children.every((node) => "found" in node.dataset))

  paintPdfPassage(container, match, "found", () => words)
  assert.equal(children.length, 2, "repainting does not pile boxes up")
  paintPdfPassage(container, null, "found", () => words)
  assert.equal(children.length, 0)
})
