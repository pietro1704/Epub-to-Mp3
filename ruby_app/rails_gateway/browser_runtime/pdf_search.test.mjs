import test from "node:test"
import assert from "node:assert/strict"
import { ReaderSession } from "../app/javascript/runtime/reader_session.js"
import { DEFAULT_READER_PREFS } from "../app/javascript/runtime/reader_preferences.js"

const pages = {
  1: [ "The harbor was quiet. A Lantern moved", "along the pier." ],
  2: [ "Nobody answered the bell." ],
  3: [ "The second lan", "tern burned until dawn." ],
}
const open = async ({ drawn = pages } = {}) => {
  const session = new ReaderSession({ inspect: async () => assert.fail("EPUB inspector used for a PDF"),
    inspectPdf: async () => ({ bookTitle: "Synthetic", chapters: [ { index: "1", name: "Only", sourcePath: "page-1", text: "x" } ] }),
    render: async () => assert.fail("EPUB renderer used for a PDF"),
    preferences: { ...DEFAULT_READER_PREFS, followAudio: true }, savePreferences: () => {} })
  await session.open({ id: "pdf", file: new File([ "%PDF" ], "book.pdf") })
  for (const [ page, items ] of Object.entries(drawn)) session.setPdfPageText(Number(page), items)
  session.setPdfVisiblePages([ 1 ])
  return session
}

test("searching a PDF shows the first match, highlighted, and keeps the pages on screen", async () => {
  const session = await open()
  await session.search("lantern")
  const state = session.snapshot()
  assert.equal(state.phase, "ready")
  assert.equal(state.pdfSearch.total, 2)
  assert.equal(state.matchIndex, 0)
  assert.deepEqual(state.pdfSearch.match, [ { page: 1, startItem: 0, startOffset: 24, endItem: 0, endOffset: 31 } ])
  assert.equal(state.pdfReveal.page, 1)
})

test("next and previous walk the PDF matches in page order and wrap", async () => {
  const session = await open()
  await session.search("lantern")
  session.moveMatch(1)
  assert.equal(session.snapshot().matchIndex, 1)
  assert.equal(session.snapshot().pdfReveal.page, 3)
  assert.deepEqual(session.snapshot().pdfSearch.match, [ { page: 3, startItem: 0, startOffset: 11, endItem: 1, endOffset: 4 } ])
  session.moveMatch(1)
  assert.equal(session.snapshot().matchIndex, 0)
  session.moveMatch(-1)
  assert.equal(session.snapshot().matchIndex, 1)
})

test("a match on a page drawn after the search appears, and an empty query clears it", async () => {
  const session = await open({ drawn: { 1: [ "Nothing here." ] } })
  await session.search("dawn")
  assert.equal(session.snapshot().pdfSearch.total, 0)
  assert.equal(session.snapshot().matchIndex, -1)
  session.setPdfPageText(2, [ "Until dawn." ])
  assert.equal(session.snapshot().matchIndex, 0)
  assert.equal(session.snapshot().pdfReveal.page, 2)
  await session.search("")
  assert.equal(session.snapshot().pdfSearch, null)
  assert.equal(session.snapshot().matchIndex, -1)
})

test("moving to a match pauses following, so the next segment does not pull the reader back", async () => {
  const session = await open()
  await session.followAudio({ bookId: "pdf", chapterIndex: "1", segmentText: "The harbor was quiet." })
  await session.search("dawn")
  assert.equal(session.snapshot().followPaused, true)
  const reveal = session.snapshot().pdfReveal
  await session.followAudio({ bookId: "pdf", chapterIndex: "1", segmentText: "Nobody answered the bell." })
  assert.deepEqual(session.snapshot().pdfReveal, reveal)
})

test("previous and next page turn the PDF, as the arrow keys do", async () => {
  const session = await open()
  session.turnPdfPage(1)
  assert.equal(session.snapshot().pdfReveal.page, 2)
  session.setPdfVisiblePages([ 2 ])
  session.turnPdfPage(-1)
  assert.equal(session.snapshot().pdfReveal.page, 1)
  session.setPdfVisiblePages([ 1 ])
  const reveal = session.snapshot().pdfReveal
  session.turnPdfPage(-1)
  assert.deepEqual(session.snapshot().pdfReveal, reveal)
})
