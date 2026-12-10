import { firstPage } from "runtime/pdf_listening"

/** PDF and OCR session behaviour of the reader session. Methods are installed on ReaderSession.prototype. */
export class ReaderSessionPdf {
  async openPdfChapters(book, revision) {
    let document
    // A PDF without readable text is still shown; it just has nothing to listen to.
    // The queue has usually inspected the file already; extracting a large PDF twice would stall the page.
    try { document = book.document?.chapters.length ? book.document : await this.inspectPdf?.(book.file) } catch { return }
    if (!document || revision !== this.revision) return
    this.document = document
    Object.assign(this.state, { chapters: document.chapters, chapterIndex: document.chapters[0]?.index ?? null,
      skippedPages: document.skippedPages ?? 0 })
    // Playback may have started while the chapters were being extracted.
    this.refreshPdf({ audio: this.following() })
  }

  async offerOcr(book, revision) {
    if (!this.ocr || revision !== this.revision) return
    try {
      const scanned = await this.ocr.scannedPages(book.file)
      if (!scanned.length || revision !== this.revision) return
      const model = this.ocr.modelFor(book.document?.language)
      const done = scanned.every((page) => this.recognised.has(page))
      const installed = done || await this.ocr.installed(model)
      if (revision !== this.revision) return
      this.scanned = scanned
      this.ocrModel = model
      this.state.pdfOcr = { phase: done ? "done" : "offer", total: scanned.length,
        page: done ? scanned.length : 0, installed, bytes: model.bytes }
      this.notify()
    } catch {
      // Without the list of scanned pages there is nothing to offer; the PDF stays readable.
    }
  }

  /** Runs only from the reader's button; it may download the language model. */
  async recognizeScans() {
    if (this.state.pdfOcr?.busy || ![ "offer", "error" ].includes(this.state.pdfOcr?.phase)) return
    const revision = this.revision
    const book = this.book
    const model = this.ocrModel
    const current = () => revision === this.revision
    const step = (changes) => {
      if (!current()) return
      this.state.pdfOcr = { ...this.state.pdfOcr, ...changes }
      this.notify()
    }
    let reader
    try {
      // Hides the button while the engine loads, so a second press does nothing.
      step({ busy: true })
      if (!this.state.pdfOcr.installed) {
        step({ phase: "installing", page: 0 })
        await this.ocr.install(model)
        step({ installed: true })
      }
      if (!current()) return
      reader = await this.ocr.open(model, book.file)
      for (const [ position, page ] of this.scanned.entries()) {
        if (this.recognised.has(page)) continue
        step({ phase: "reading", page: position + 1 })
        if (!current()) return
        const result = await reader.read(page)
        if (!current()) return
        const { text: raw, words = [] } = typeof result === "string" ? { text: result } : result
        const text = raw.trim()
        this.words.set(page, words)
        book.ocrWords = { ...book.ocrWords, [page]: words }
        this.recognised.set(page, text)
        book.ocrPages = { ...book.ocrPages, [page]: text }
        this.setPdfPageText(page, [])
      }
      await this.applyRecognised(book, revision)
      step({ phase: "done", page: this.scanned.length, busy: false })
    } catch (error) {
      // The pages already read stay searchable and can be narrated.
      await this.applyRecognised(book, revision).catch(() => {})
      step({ phase: "error", error: String(error?.message ?? error), busy: false })
    } finally {
      await reader?.close()
    }
  }

  /** Word boxes of a recognised page, for highlighting what has no text layer. */
  ocrWords(page) { return this.words?.get(page) }

  async applyRecognised(book, revision) {
    const pages = Object.fromEntries([ ...this.recognised ].filter(([ , text ]) => text))
    if (!Object.keys(pages).length || revision !== this.revision) return
    const document = await this.ocr.inspect(book.file, pages)
    if (revision !== this.revision) return
    const named = { ...document, bookTitle: document.bookTitle || this.state.title }
    // Conversion reads the queued book's chapters, which now include the scanned text.
    book.document = this.document = named
    Object.assign(this.state, { chapters: named.chapters, chapterIndex: named.chapters[0]?.index ?? null,
      skippedPages: named.skippedPages ?? 0 })
    this.refreshPdf({ audio: this.following() })
  }

  setPdfPageText(page, items) {
    const text = this.recognised.get(page)
    // A scan has no text layer; its recognised text stands in for it.
    this.pdf.setPageText(page, text ? [ text ] : items)
    this.state.pdfPageCount = this.pdf.pages.size
    // A search typed while pages were still being drawn also covers the new ones.
    if (this.state.query) this.findInPdf()
    else this.notify()
    // The narrated page may be drawn after playback reached it.
    if (this.playback && !this.state.pdfMatch) this.refreshPdf({ audio: this.following() })
  }

  /** `pages` are the ones on screen; `current` is the one being read. */
  setPdfVisiblePages(pages, current) {
    if (!pages.length) return
    const wasShown = this.pdf.isVisible(this.state.pdfMatch)
    this.pdf.setVisible(pages, current)
    const turned = this.state.pdfPage !== this.pdf.current
    this.state.pdfPage = this.pdf.current
    if (turned) this.followPdfChapter()
    // Only the reader moves away from a visible passage; the view's own scrolls move towards it.
    if (wasShown && !this.pdf.isVisible(this.state.pdfMatch) && this.following()) {
      this.state.followPaused = true
      this.pauseAudioChapter = this.playback?.chapterIndex ?? null
      this.notify()
    } else if (turned) this.notify()
  }

  /** The chapter list, the title and "listen from this chapter" name the page being read. */
  followPdfChapter() {
    const { chapters, chapterIndex } = this.state
    const chapter = this.pdf.chapterAt(chapters, this.pdf.current)
    const selected = chapters.find((entry) => entry.index === chapterIndex)
    // Two outline entries may share a page: the chosen one stays.
    if (chapter && firstPage(chapter) !== firstPage(selected)) this.state.chapterIndex = chapter.index
  }

  /** The previous or next PDF page, from the pager and the arrow keys. */
  turnPdfPage(delta) {
    const page = this.pdf.current + delta
    if (this.pdf.pages.has(page)) this.moveInPdf(page, "page")
  }

  findInPdf() {
    const matches = this.pdf.find(this.state.query)
    const index = Math.min(this.state.matchIndex, matches.length - 1)
    this.pdfMatches = matches
    this.state.pdfSearch = this.state.query.trim() ? { total: matches.length, match: matches[index] ?? null } : null
    if (index < 0 && matches.length) return this.showPdfMatch(0)
    this.state.matchIndex = index
    this.notify()
  }

  showPdfMatch(index) {
    const match = this.pdfMatches[index]
    this.state.matchIndex = index
    this.state.pdfSearch = { total: this.pdfMatches.length, match }
    this.moveInPdf(match[0].page, "found")
  }

  // The reader chose where to look, so the narration stops pulling the view back.
  moveInPdf(page, target) {
    if (this.playback) {
      this.state.followPaused = true
      this.pauseAudioChapter = this.playback.chapterIndex
    }
    this.state.pdfReveal = this.pdf.reveal(page, target)
    this.notify()
  }

  pdfWordTarget(page, item, offset) { return this.pdf.wordTarget(this.state.chapters, page, item, offset) }
  pdfListenTarget() { return this.pdf.listenTarget(this.state.chapters) }

  following() { return this.state.preferences.followAudio && !this.state.followPaused }

  refreshPdf({ audio = false } = {}) {
    const playback = this.playback?.bookId === this.state.bookId ? this.playback : null
    this.state.pdfMatch = this.pdf.locate(this.state.chapters, playback)
    if (audio && this.state.pdfMatch && !this.pdf.isVisible(this.state.pdfMatch)) {
      this.state.pdfReveal = this.pdf.reveal(this.state.pdfMatch[0].page)
    }
    this.notify()
  }
}
