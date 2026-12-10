import { BookQueue } from "runtime/book_queue"
import { loadConverterRuntime } from "runtime/converter_runtime"
import { Highlights } from "runtime/highlights"
import { ReaderSession } from "runtime/reader_session"
import { inspectReaderBook, renderReaderAudio, renderReaderChapter } from "runtime/reader_runtime"
import { loadReaderPreferences, saveReaderPreferences } from "runtime/reader_preferences"
import { createConversionPlatform } from "runtime/conversion_platform"
import { ConversionWorkspace } from "runtime/conversion_workspace"
import { latencyObservations } from "runtime/latency_observation"
import { browserOcr } from "runtime/ocr_engine"

/** Inspect locally. Neither File nor its bytes are sent to a server. */
export async function inspectBook(file) {
  if (/\.pdf$/i.test(file.name)) {
    // A PDF without readable text is still listed and read; it only has nothing to convert.
    return inspectPdfBook(file).catch(() => ({ bookTitle: pdfTitle(file), bookAuthor: "", chapters: [] }))
  }
  const runtime = await loadConverterRuntime()
  const document = JSON.parse(runtime.inspect_epub(new Uint8Array(await file.arrayBuffer())))
  if (!document || !Array.isArray(document.chapters)) throw new Error("Invalid EPUB inspection result.")
  return document
}

const pdfTitle = (file) => file.name.replace(/\.pdf$/i, "")

async function inspectPdfBook(file) {
  const runtime = await loadConverterRuntime()
  const document = JSON.parse(runtime.inspect_pdf(new Uint8Array(await file.arrayBuffer()), file.name))
  if (!document || !Array.isArray(document.chapters)) throw new Error("Invalid PDF inspection result.")
  return { ...document, bookTitle: document.bookTitle || pdfTitle(file) }
}

// Turbo replaces the document body for preferences, but keeps this module and
// the File objects alive. Controllers subscribe again when their view mounts.
export const bookQueue = new BookQueue(inspectBook)

// Access to localStorage itself can throw in restricted browser contexts.
let pageStorage
try { pageStorage = window.localStorage } catch { /* Preferences stay in memory. */ }
const highlightStores = new Map()
/** The reader's own highlights for a book, one shared store per book. */
export function highlightsFor(bookId) {
  if (!highlightStores.has(bookId)) highlightStores.set(bookId, new Highlights(pageStorage, bookId))
  return highlightStores.get(bookId)
}
export const readerSession = new ReaderSession({
  highlights: highlightsFor,
  inspect: inspectReaderBook, inspectPdf: inspectPdfBook, render: renderReaderChapter, renderAudio: renderReaderAudio,
  preferences: loadReaderPreferences(pageStorage),
  savePreferences: (preferences) => saveReaderPreferences(pageStorage, preferences),
  latency: latencyObservations,
  ocr: browserOcr({
    pdfWorkerSrc: () => document.querySelector('[data-controller~="reader"]')?.dataset.readerPdfWorkerValue,
    fallbackLanguage: () => document.documentElement.lang,
  }),
})
bookQueue.subscribe((books) => {
  if (readerSession.state.bookId && !books.some((book) => book.id === readerSession.state.bookId)) readerSession.close()
})

/** @type {Promise<ConversionWorkspace> | undefined} */
let conversion
/**
 * The conversion workspace, created on first use. The test page may name a
 * fixture synthesis module (rendered only when Rails.env.test?) so system
 * tests convert without model files; production renders no such tag.
 */
export function conversionWorkspace() {
  conversion ??= (async () => {
    const fixture = document.querySelector('meta[name="conversion-test-fixture"]')?.getAttribute("content")
    const synthesis = fixture ? (await import(fixture)).synthesis : undefined
    const { client } = createConversionPlatform({ storage: pageStorage, synthesis })
    return new ConversionWorkspace({ client, storage: pageStorage })
  })()
  return conversion
}
