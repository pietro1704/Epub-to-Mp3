import { BookQueue } from "runtime/book_queue"
import { loadConverterRuntime, runtimeBaseUrl } from "runtime/converter_runtime"
import { createBookInspection } from "runtime/book_inspection"
import { createInspectionClient } from "runtime/inspection_client"
import { Highlights } from "runtime/highlights"
import { ReaderSession } from "runtime/reader_session"
import { renderReaderAudio, renderReaderChapter } from "runtime/reader_runtime"
import { loadReaderPreferences, saveReaderPreferences } from "runtime/reader_preferences"
import { createConversionPlatform } from "runtime/conversion_platform"
import { ConversionWorkspace } from "runtime/conversion_workspace"
import { latencyObservations } from "runtime/latency_observation"
import { browserOcr } from "runtime/ocr_engine"

const INSPECT_WORKER_PATH = "workers/inspect_worker.js"
const PAGE_INSPECTION = createBookInspection({
  inspectInWorker: createInspectionClient(() => new Worker(new URL(INSPECT_WORKER_PATH, runtimeBaseUrl()), { type: "module" })),
})
export const inspectBook = PAGE_INSPECTION.inspectBook
const { inspectPdfBook, inspectReaderBook } = PAGE_INSPECTION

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
    const { conversion_queue_json_v1: reduceQueue } = await loadConverterRuntime()
    if (typeof reduceQueue !== "function") throw new Error("The converter runtime does not provide the conversion queue.")
    return new ConversionWorkspace({ client, reduceQueue, storage: pageStorage })
  })()
  return conversion
}
