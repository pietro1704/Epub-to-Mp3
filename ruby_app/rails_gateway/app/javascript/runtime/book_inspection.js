// Book inspection for the page: the queue's conversion document, the reader's
// document and the PDF document. Parsing runs in the inspection worker, never
// on the page thread, and each (file, kind) is parsed once.

const pdfTitle = (file) => file.name.replace(/\.pdf$/i, "")

/**
 * @param {{inspectInWorker: (kind: "epub" | "reader" | "pdf", file: File) => Promise<any>}} dependencies
 */
export function createBookInspection({ inspectInWorker }) {
  /** @type {WeakMap<object, Map<string, Promise<any>>>} */
  const parsed = new WeakMap()
  const parse = (kind, file) => {
    let kinds = parsed.get(file)
    if (!kinds) parsed.set(file, kinds = new Map())
    let result = kinds.get(kind)
    if (!result) {
      result = inspectInWorker(kind, file)
      kinds.set(kind, result)
      // A failure is retried by the next caller.
      result.catch(() => { if (kinds.get(kind) === result) kinds.delete(kind) })
    }
    return result
  }

  async function inspectPdfBook(file) {
    const document = await parse("pdf", file)
    if (!document || !Array.isArray(document.chapters)) throw new Error("Invalid PDF inspection result.")
    return { ...document, bookTitle: document.bookTitle || pdfTitle(file) }
  }

  /** Inspect locally. Neither File nor its bytes are sent to a server. */
  async function inspectBook(file) {
    if (/\.pdf$/i.test(file.name)) {
      // A PDF without readable text is still listed and read; it only has nothing to convert.
      return inspectPdfBook(file).catch(() => ({ bookTitle: pdfTitle(file), bookAuthor: "", chapters: [] }))
    }
    const document = await parse("epub", file)
    if (!document || !Array.isArray(document.chapters)) throw new Error("Invalid EPUB inspection result.")
    return document
  }

  async function inspectReaderBook(file) {
    const document = await parse("reader", file)
    if (!document || !Array.isArray(document.chapters)) throw new Error("Invalid reader book document.")
    return document
  }

  return { inspectBook, inspectPdfBook, inspectReaderBook }
}
