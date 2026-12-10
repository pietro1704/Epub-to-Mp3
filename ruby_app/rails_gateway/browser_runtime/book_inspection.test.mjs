import test from "node:test"
import assert from "node:assert/strict"
import { createBookInspection } from "../app/javascript/runtime/book_inspection.js"

const epubDocument = { bookTitle: "Book", bookAuthor: "A", chapters: [ { index: 0, name: "One" } ] }
const pdfDocument = { bookTitle: "", chapters: [] }

// A runtime stand-in that counts every parse and records the thread it ran on.
function harness() {
  const calls = { mainThread: [], worker: [] }
  const run = (log) => ({
    inspect_epub: () => { log.push("epub"); return JSON.stringify(epubDocument) },
    inspect_pdf: () => { log.push("pdf"); return JSON.stringify(pdfDocument) },
    reader_inspect_epub_json_v1: () => { log.push("reader"); return JSON.stringify(epubDocument) },
  })
  const worker = async (kind) => { calls.worker.push(kind); return JSON.parse(run([])[{ epub: "inspect_epub", pdf: "inspect_pdf", reader: "reader_inspect_epub_json_v1" }[kind]]()) }
  const inspection = createBookInspection({ loadRuntime: async () => run(calls.mainThread), inspectInWorker: worker })
  return { calls, inspection }
}

test("inspection never parses on the main thread", async () => {
  const { calls, inspection } = harness()
  await inspection.inspectBook(new File([ "x" ], "a.epub"))
  await inspection.inspectReaderBook(new File([ "x" ], "a.epub"))
  await inspection.inspectBook(new File([ "x" ], "p.pdf"))
  assert.deepEqual(calls.mainThread, [])
  assert.deepEqual(calls.worker, [ "epub", "reader", "pdf" ])
})

test("a file is parsed once per document kind however many callers ask", async () => {
  const { calls, inspection } = harness()
  const file = new File([ "x" ], "p.pdf")
  await Promise.all([ inspection.inspectBook(file), inspection.inspectPdfBook(file), inspection.inspectPdfBook(file) ])
  await inspection.inspectPdfBook(file)
  assert.deepEqual(calls.worker, [ "pdf" ])
})

test("a failed parse is not cached", async () => {
  let attempts = 0
  const inspection = createBookInspection({
    loadRuntime: async () => assert.fail("main thread"),
    inspectInWorker: async () => { if (++attempts === 1) throw new Error("boom"); return epubDocument },
  })
  const file = new File([ "x" ], "a.epub")
  await assert.rejects(inspection.inspectBook(file), /boom/)
  assert.equal((await inspection.inspectBook(file)).bookTitle, "Book")
})

test("a PDF without a title or readable text still lists", async () => {
  const { inspection } = harness()
  assert.equal((await inspection.inspectPdfBook(new File([ "x" ], "paper.pdf"))).bookTitle, "paper")
})
