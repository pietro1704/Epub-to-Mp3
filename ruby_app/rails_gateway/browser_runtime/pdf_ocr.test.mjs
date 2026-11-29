import assert from "node:assert/strict"
import test from "node:test"
import { ReaderSession } from "../app/javascript/runtime/reader_session.js"
import { DEFAULT_READER_PREFS } from "../app/javascript/runtime/reader_preferences.js"

const model = { language: "por", file: "por.traineddata", bytes: 1_982_756 }
const recognised = { 1: "O faroleiro contou sete barcos.", 2: "Ninguem atendeu o sino." }

function scanner({ installed = false, failPage = null } = {}) {
  const calls = []
  return {
    calls,
    scannedPages: async () => [ 1, 2 ],
    modelFor: () => model,
    installed: async () => installed,
    install: async () => { calls.push("install") },
    open: async () => ({
      read: async (page) => {
        calls.push(`read ${page}`)
        if (page === failPage) throw new Error("synthetic recognition failure")
        return recognised[page]
      },
      close: async () => { calls.push("close") },
    }),
    inspect: async (_file, pages) => ({ bookTitle: "Scan", chapters: [
      { index: "1", name: "Only", sourcePath: "page-1", text: Object.values(pages).join(" ") } ] }),
  }
}

async function open(ocr) {
  const session = new ReaderSession({
    inspect: async () => assert.fail("EPUB inspector used for a PDF"),
    // A PDF that is only a scan has no readable text.
    inspectPdf: async () => { throw new Error("OCR is required") },
    render: async () => assert.fail("EPUB renderer used for a PDF"),
    preferences: { ...DEFAULT_READER_PREFS }, savePreferences: () => {}, ocr })
  await session.open({ id: "pdf", file: new File([ "%PDF" ], "scan.pdf") })
  for (const page of [ 1, 2 ]) session.setPdfPageText(page, [])
  session.setPdfVisiblePages([ 1 ])
  return session
}

test("opening a scanned PDF offers recognition and downloads nothing", async () => {
  const ocr = scanner()
  const session = await open(ocr)
  assert.deepEqual(session.snapshot().pdfOcr,
    { phase: "offer", total: 2, page: 0, installed: false, bytes: model.bytes })
  assert.deepEqual(ocr.calls, [])
})

test("recognising reports each page and makes the text searchable and listenable", async () => {
  const ocr = scanner()
  const session = await open(ocr)
  const seen = []
  session.subscribe((state) => { if (state.pdfOcr) seen.push(`${state.pdfOcr.phase} ${state.pdfOcr.page}`) })

  await session.recognizeScans()

  assert.deepEqual(ocr.calls, [ "install", "read 1", "read 2", "close" ])
  assert.deepEqual([ ...new Set(seen) ].filter((step) => step !== "offer 0"),
    [ "installing 0", "reading 1", "reading 2", "done 2" ])
  // The page view reports a scan's empty text layer again whenever it redraws.
  session.setPdfPageText(2, [])
  await session.search("sino")
  assert.equal(session.snapshot().pdfSearch.total, 1)
  assert.equal(session.snapshot().pdfReveal.page, 2)
  assert.equal(session.snapshot().chapters.length, 1)
  session.setPdfVisiblePages([ 2 ])
  assert.deepEqual(session.pdfListenTarget(), { chapterIndex: "1", pageText: "Ninguem atendeu o sino." })
})

test("a failure keeps the pages already read and can be retried", async () => {
  const ocr = scanner({ installed: true, failPage: 2 })
  const session = await open(ocr)
  await session.recognizeScans()
  assert.equal(session.snapshot().pdfOcr.phase, "error")
  await session.search("faroleiro")
  assert.equal(session.snapshot().pdfSearch.total, 1)
  assert.deepEqual(ocr.calls, [ "read 1", "read 2", "close" ])
})

test("closing the book stops the recognition before the next page", async () => {
  const ocr = scanner({ installed: true })
  const session = await open(ocr)
  session.subscribe((state) => { if (state.pdfOcr?.page === 1) session.close() })
  await session.recognizeScans()
  assert.deepEqual(ocr.calls, [ "close" ])
})
