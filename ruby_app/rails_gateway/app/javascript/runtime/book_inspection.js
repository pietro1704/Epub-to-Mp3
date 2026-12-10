// Book inspection for the page: the queue's conversion document, the reader's
// document and the PDF document. Each (file, kind) is parsed once.

const pdfTitle = (file) => file.name.replace(/\.pdf$/i, "")

/**
 * @param {{loadRuntime: () => Promise<any>}} dependencies
 */
export function createBookInspection({ loadRuntime }) {
  const parse = async (kind, file) => {
    const runtime = await loadRuntime()
    const bytes = new Uint8Array(await file.arrayBuffer())
    if (kind === "pdf") return JSON.parse(runtime.inspect_pdf(bytes, file.name))
    if (kind === "reader") {
      if (typeof runtime.reader_inspect_epub_json_v1 !== "function") throw new Error("The embedded runtime does not provide reader_inspect_epub_json_v1.")
      return JSON.parse(runtime.reader_inspect_epub_json_v1(bytes))
    }
    return JSON.parse(runtime.inspect_epub(bytes))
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
