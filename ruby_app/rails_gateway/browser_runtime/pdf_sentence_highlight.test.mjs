import test from "node:test"
import assert from "node:assert/strict"
import { PdfListening } from "../app/javascript/runtime/pdf_listening.js"

const chapters = [ { index: "1", name: "First", sourcePath: "page-1", text: "" } ]

const listening = (pages) => {
  const pdf = new PdfListening()
  for (const [ page, items ] of Object.entries(pages)) pdf.setPageText(Number(page), items)
  return pdf
}

/** The playback the stream player publishes while `spoken` is the audible sentence of `segmentText`. */
const speaking = (segmentText, spoken, from = 0) => {
  const start = Array.from(segmentText.slice(0, segmentText.indexOf(spoken, from))).length
  return { chapterIndex: "1", segmentText, sentence: [ start, start + Array.from(spoken).length ] }
}

/** The highlighted text, page by page. */
const highlighted = (pages, match) => match?.map((part) => {
  const items = pages[part.page].slice(part.startItem, part.endItem + 1)
  items[items.length - 1] = items.at(-1).slice(0, part.endOffset)
  items[0] = items[0].slice(part.startOffset)
  return [ part.page, items.join(" ") ]
})

test("a known sentence narrows the PDF highlight, across a page break", () => {
  const pages = { 1: [ "The harbor was quiet at dawn. A lantern", "moved along the pier and" ], 2: [ "stopped beside the old boat." ] }
  const segment = "The harbor was quiet at dawn. A lantern moved along the pier and stopped beside the old boat."
  const match = listening(pages).locate(chapters, speaking(segment, "A lantern moved along the pier and stopped beside the old boat."))
  // Punctuation after the last letter is not part of a passage match.
  assert.deepEqual(highlighted(pages, match),
    [ [ 1, "A lantern moved along the pier and" ], [ 2, "stopped beside the old boat" ] ])
})

test("a repeated short sentence stays inside the audible segment", () => {
  const pages = { 1: [ "Nobody came. The first night passed slowly." ], 2: [ "The second night was colder. Nobody came." ] }
  const match = listening(pages).locate(chapters, speaking("The second night was colder. Nobody came.", "Nobody came."))
  assert.deepEqual(highlighted(pages, match), [ [ 2, "Nobody came" ] ])
})

test("the second of two equal sentences in one segment is the one highlighted", () => {
  const pages = { 1: [ "He knocked again. The door stayed shut.", "He knocked again." ] }
  const segment = "He knocked again. The door stayed shut. He knocked again."
  const match = listening(pages).locate(chapters, speaking(segment, "He knocked again.", 1))
  assert.equal(match[0].startItem, 1)
})

test("a sentence after a running header that splits the segment is still found", () => {
  const pages = { 1: [ "The keeper climbed the stairs before sunrise." ], 2: [ "CHAPTER HEADER 12", "He lit the lamp at the top." ] }
  const segment = "The keeper climbed the stairs before sunrise. He lit the lamp at the top."
  const match = listening(pages).locate(chapters, speaking(segment, "He lit the lamp at the top."))
  assert.deepEqual(highlighted(pages, match), [ [ 2, "He lit the lamp at the top" ] ])
})

test("a sentence missing from the text layer keeps the segment highlight", () => {
  const pages = { 1: [ "The keeper climbed the stairs before sunrise." ] }
  const segment = "The keeper climbed the stairs before sunrise. Words the page does not carry."
  const pdf = listening(pages)
  assert.deepEqual(pdf.locate(chapters, speaking(segment, "Words the page does not carry.")),
    pdf.locate(chapters, { chapterIndex: "1", segmentText: segment }))
})
