import test from "node:test"
import assert from "node:assert/strict"
import { ReaderSession } from "../app/javascript/runtime/reader_session.js"
import { DEFAULT_READER_PREFS } from "../app/javascript/runtime/reader_preferences.js"

// Chapters as Rust's inspect_pdf returns them: one per outline entry, `page-N` is its first page.
const pdfDocument = { bookTitle: "Synthetic", chapters: [
  { index: "1", name: "First", sourcePath: "page-1",
    text: "The harbor was quiet at dawn. A lantern moved along the pier and stopped beside the old boat." },
  { index: "2", name: "Second", sourcePath: "page-4",
    text: "Nobody answered the second bell. The tide kept rising under the wooden stairs." },
] }
// Text-layer items per page. Page 3 has no text; a sentence runs from page 1 into page 2.
const pages = {
  1: [ "The harbor was quiet at dawn. A lantern", "moved along the pier and" ],
  2: [ "stopped beside the old boat." ],
  3: [],
  4: [ "Nobody answered the second bell. The tide kept", "rising under the wooden stairs." ],
}
const open = async () => {
  const session = new ReaderSession({ inspect: async () => assert.fail("EPUB inspector used for a PDF"),
    inspectPdf: async () => pdfDocument, render: async () => assert.fail("EPUB renderer used for a PDF"),
    preferences: { ...DEFAULT_READER_PREFS, followAudio: true }, savePreferences: () => {} })
  await session.open({ id: "pdf", file: new File([ "%PDF" ], "book.pdf") })
  for (const [ page, items ] of Object.entries(pages)) session.setPdfPageText(Number(page), items)
  session.setPdfVisiblePages([ 1 ])
  return session
}
const speak = (session, chapterIndex, segmentText) => session.followAudio({ bookId: "pdf", chapterIndex, segmentText })

test("a PDF opens with its pages and the chapters Rust found in it", async () => {
  const session = await open()
  assert.equal(session.snapshot().phase, "ready")
  assert.ok(session.snapshot().pdf)
  assert.deepEqual(session.snapshot().chapters.map((chapter) => chapter.index), [ "1", "2" ])
})

test("listening from a page starts at that page's text, passing textless pages", async () => {
  const session = await open()
  session.setPdfVisiblePages([ 2, 3 ])
  const second = session.pdfListenTarget()
  assert.equal(second.chapterIndex, "1")
  assert.ok(second.pageText.startsWith("stopped beside the old boat."), second.pageText)
  session.setPdfVisiblePages([ 3 ])
  const third = session.pdfListenTarget()
  assert.equal(third.chapterIndex, "2")
  assert.ok(third.pageText.startsWith("Nobody answered"), third.pageText)
})

test("the current chapter follows the page being read", async () => {
  const session = await open()
  session.setPdfVisiblePages([ 4 ])
  assert.equal(session.snapshot().chapterIndex, "2")
  session.setPdfVisiblePages([ 2, 3 ])
  assert.equal(session.snapshot().chapterIndex, "1")
})

test("the narrated passage is located on the text layer, across a page break", async () => {
  const session = await open()
  await speak(session, "1", "A lantern moved along the pier and stopped beside the old boat.")
  const match = session.snapshot().pdfMatch
  assert.deepEqual(match.map((part) => part.page), [ 1, 2 ])
  assert.deepEqual(match[0], { page: 1, startItem: 0, startOffset: 30, endItem: 1, endOffset: 24 })
  assert.deepEqual(match[1], { page: 2, startItem: 0, startOffset: 0, endItem: 0, endOffset: 27 })
})

test("play asks which position only while the highlight is off the visible pages", async () => {
  const session = await open()
  await speak(session, "1", "The harbor was quiet at dawn.")
  assert.equal(session.audioOffPage(), false)
  session.setPdfVisiblePages([ 4 ])
  assert.equal(session.audioOffPage(), true)
  session.setPdfVisiblePages([ 1, 2 ])
  assert.equal(session.audioOffPage(), false)
})

test("the view follows the narration until the reader scrolls away", async () => {
  const session = await open()
  await speak(session, "2", "Nobody answered the second bell.")
  assert.equal(session.snapshot().pdfReveal.page, 4)
  session.setPdfVisiblePages([ 4 ])
  session.setPdfVisiblePages([ 1 ])
  assert.equal(session.snapshot().followPaused, true)
  const before = session.snapshot().pdfReveal
  await speak(session, "2", "The tide kept rising under the wooden stairs.")
  assert.deepEqual(session.snapshot().pdfReveal, before)
  await session.showAudio()
  assert.equal(session.snapshot().pdfReveal.page, 4)
  assert.notEqual(session.snapshot().pdfReveal.id, before.id)
})

test("narration that started before the PDF chapters arrived is followed once they do", async () => {
  let deliver
  const session = new ReaderSession({ inspect: async () => assert.fail("EPUB inspector used for a PDF"),
    inspectPdf: () => new Promise((resolve) => { deliver = resolve }),
    render: async () => assert.fail("EPUB renderer used for a PDF"),
    preferences: { ...DEFAULT_READER_PREFS, followAudio: true }, savePreferences: () => {} })
  const opening = session.open({ id: "pdf", file: new File([ "%PDF" ], "book.pdf") })
  await speak(session, "2", "Nobody answered the second bell.")
  for (const [ page, items ] of Object.entries(pages)) session.setPdfPageText(Number(page), items)
  session.setPdfVisiblePages([ 1 ])
  deliver(pdfDocument)
  await opening
  assert.equal(session.snapshot().pdfReveal?.page, 4)
})

// A recognised scan is one item holding every line, running header included.
test("listening from a recognised page skips the header line the narration leaves out", async () => {
  const session = await open()
  session.setPdfPageText(4, [ "Scanned page number 4.\n\nNobody answered the second bell. The tide kept\nrising under the wooden stairs." ])
  session.setPdfVisiblePages([ 4 ])
  const target = session.pdfListenTarget()
  assert.ok(target, "no listen target")
  assert.equal(target.chapterIndex, "2")
  assert.ok(target.pageText.startsWith("Nobody answered"), target.pageText)
})
