import { PdfListening, firstPage } from "runtime/pdf_listening"

/**
 * Reader selection and presentation state. The injected runtime owns all
 * sanitisation, text offsets, pagination, search and highlight generation.
 * Module singleton ownership keeps this state alive across Turbo navigation.
 */
export class ReaderSession {
  constructor({ inspect, inspectPdf, render, renderAudio, preferences, savePreferences, latency, ocr, highlights }) {
    this.highlightStore = highlights
    this.ocr = ocr
    /** Page number to recognised text for the scanned pages of the open PDF. */
    this.recognised = new Map()
    this.inspect = inspect
    this.inspectPdf = inspectPdf
    this.pdf = new PdfListening()
    /** Optional LatencyObservationStore; reader-open journeys are recorded as in React (P-44). */
    this.latency = latency
    this.journey = ""
    this.retryOpening = false
    this.render = render
    /** Optional: narration pages for an already paginated chapter, so following never re-paginates. */
    this.renderAudio = renderAudio
    /** The audio-free pagination of the chapter on screen, with the layout it was made for. */
    this.base = null
    this.savePreferences = savePreferences
    this.listeners = new Set()
    this.revision = 0
    this.audioRevision = 0
    this.book = null
    this.document = null
    this.playback = null
    this.pauseAudioChapter = null
    this.state = {
      bookId: null, title: "", author: "", chapters: [], chapterIndex: null,
      phase: "idle", error: "", result: null, pageIndex: 0,
      query: "", pdf: null, pdfOcr: null, skippedPages: 0, pdfMatch: null, pdfReveal: null, matchIndex: -1, preferences, modal: false, followPaused: false,
      anchorTarget: null, linkUnavailable: false, linkPreview: null,
    }
    this.linkRevision = 0
  }

  snapshot() { return { ...this.state, preferences: { ...this.state.preferences } } }
  subscribe(listener) {
    this.listeners.add(listener)
    listener(this.snapshot())
    return () => this.listeners.delete(listener)
  }
  notify() { for (const listener of this.listeners) listener(this.snapshot()) }

  async open(book) {
    const revision = ++this.revision
    this.startJourney()
    this.book = book
    this.document = null
    this.playback = null
    this.pauseAudioChapter = null
    this.pdf.reset()
    // Kept on the queued book, so reopening it does not read its pages again.
    this.recognised = new Map(Object.entries(book.ocrPages ?? {}).map(([ page, text ]) => [ Number(page), text ]))
    this.words = new Map(Object.entries(book.ocrWords ?? {}).map(([ page, words ]) => [ Number(page), words ]))
    this.scanned = []
    Object.assign(this.state, {
      pdfOcr: null,
      bookId: book.id, title: book.document?.bookTitle ?? book.file.name,
      author: book.document?.bookAuthor ?? "", chapters: [], chapterIndex: null,
      phase: "loading", error: "", result: null, pageIndex: 0, query: "", pdf: null,
      pdfMatch: null, pdfReveal: null, pdfSearch: null, pdfPage: 1, pdfPageCount: 0, skippedPages: 0,
      matchIndex: -1, followPaused: false, anchorTarget: null, linkUnavailable: false, linkPreview: null,
    })
    this.notify()
    if (/\.pdf$/i.test(book.file.name)) {
      // A PDF is drawn page by page by the PDF view; its chapters only serve listening.
      Object.assign(this.state, { phase: "ready", pdf: book.file })
      this.notify()
      await this.openPdfChapters(book, revision)
      return this.offerOcr(book, revision)
    }
    try {
      const document = await this.inspect(book.file)
      if (revision !== this.revision) return
      this.document = document
      Object.assign(this.state, {
        title: document.bookTitle || this.state.title,
        author: document.bookAuthor || this.state.author,
        chapters: document.chapters,
        chapterIndex: document.chapters[0]?.index ?? null,
      })
      await this.refresh()
    } catch (error) {
      if (revision !== this.revision) return
      this.fail(error)
    }
  }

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

  startJourney() {
    this.cancelJourney()
    this.retryOpening = false
    this.journey = this.latency?.begin("reader_open", "open_requested") ?? ""
  }

  cancelJourney() {
    if (this.journey) this.latency?.cancel(this.journey)
    this.journey = ""
  }

  close() {
    ++this.revision
    this.cancelJourney()
    this.book = null
    this.document = null
    this.playback = null
    this.pauseAudioChapter = null
    this.pdf.reset()
    Object.assign(this.state, { bookId: null, chapters: [], chapterIndex: null, result: null, phase: "idle", modal: false,
      anchorTarget: null, linkUnavailable: false, linkPreview: null, pdf: null, pdfOcr: null, pdfMatch: null, pdfReveal: null,
      pdfSearch: null, pdfPage: 1, pdfPageCount: 0 })
    this.notify()
  }

  retry() {
    if (!this.document) return this.book && this.open(this.book)
    if (this.state.phase === "error" && this.retryOpening) this.startJourney()
    return this.refresh()
  }
  setModal(modal) { this.state.modal = modal; this.notify() }

  async selectChapter(index, fragment = "") {
    const chapter = this.document?.chapters.find((chapter) => String(chapter.index) === String(index))
    if (!chapter) return
    ++this.linkRevision
    Object.assign(this.state, { anchorTarget: null, linkUnavailable: false, linkPreview: null })
    this.pauseAudioChapter = this.playback?.chapterIndex ?? null
    if (this.state.pdf) {
      const page = firstPage(chapter)
      Object.assign(this.state, { chapterIndex: chapter.index, followPaused: true })
      if (page !== null) this.state.pdfReveal = this.pdf.reveal(page)
      return this.notify()
    }
    Object.assign(this.state, { chapterIndex: chapter.index, pageIndex: 0, matchIndex: -1, followPaused: true, result: null })
    await this.refresh({ fragment })
  }

  /** Previews a book link's destination; a missing one leaves the reading position alone. */
  async followLink(index, fragment = "") {
    const link = ++this.linkRevision
    const document = this.document
    const chapter = document?.chapters.find((chapter) => String(chapter.index) === String(index))
    let preview = null
    if (chapter) {
      try {
        const result = chapter.index === this.state.chapterIndex && this.state.result
          ? this.state.result
          : await this.render(this.renderRequest(chapter))
        const anchor = fragment ? result.anchors?.find((anchor) => anchor.id === fragment) : { pageIndex: 0 }
        const page = anchor && result.pages[anchor.pageIndex]
        if (page) preview = { title: chapter.name, text: result.text.slice(page.start, page.end).trim(), index: chapter.index, fragment }
      } catch {
        preview = null
      }
    }
    // A newer link, navigation or another book replaces this one.
    if (link !== this.linkRevision || document !== this.document) return
    Object.assign(this.state, { linkPreview: preview, linkUnavailable: !preview })
    this.notify()
  }

  async goToLink() {
    const preview = this.state.linkPreview
    if (preview) await this.selectChapter(preview.index, preview.fragment)
  }

  dismissLinkPreview() {
    ++this.linkRevision
    this.state.linkPreview = null
    this.notify()
  }

  dismissLinkNotice() {
    this.state.linkUnavailable = false
    this.notify()
  }

  setPage(index) {
    ++this.linkRevision
    Object.assign(this.state, { anchorTarget: null, linkUnavailable: false, linkPreview: null })
    const count = this.state.result?.pages.length ?? 0
    this.state.pageIndex = Math.max(0, Math.min(Math.max(0, count - 1), index))
    this.notify()
  }

  async search(query) {
    this.state.query = query
    this.state.matchIndex = -1
    if (this.state.pdf) return this.findInPdf()
    await this.refresh({ search: true })
  }

  moveMatch(direction) {
    const matches = (this.state.pdf ? this.pdfMatches : this.state.result?.searchMatches) ?? []
    if (!matches.length) return
    const index = this.state.matchIndex < 0
      ? (direction < 0 ? matches.length - 1 : 0)
      : (this.state.matchIndex + direction + matches.length) % matches.length
    if (this.state.pdf) return this.showPdfMatch(index)
    this.state.matchIndex = index
    this.state.pageIndex = matches[index].pageIndex
    this.notify()
  }

  async setPreferences(preferences) {
    const enabledFollow = !this.state.preferences.followAudio && preferences.followAudio
    this.state.preferences = preferences
    this.savePreferences(preferences)
    if (enabledFollow) {
      this.state.followPaused = false
      this.pauseAudioChapter = null
      if (this.playback) return this.followAudio(this.playback)
    }
    await this.refresh()
  }

  async clearAudio(playback) {
    if (!playback || this.playback !== playback) return
    this.playback = null
    if (await this.refreshAudio()) return
    return this.refresh()
  }

  /** True when playback is highlighted in this book but not on the page being read. */
  audioOffPage() {
    const { bookId, chapterIndex, pageIndex, result } = this.state
    const playback = this.playback
    if (!playback?.segmentText || playback.bookId !== bookId) return false
    if (this.state.pdf) return Boolean(this.state.pdfMatch) && !this.pdf.isVisible(this.state.pdfMatch)
    if (playback.chapterIndex !== chapterIndex) return true
    return result?.audioMatch ? result.audioMatch.pageIndex !== pageIndex : false
  }

  /** True when the reader paused following and the control to resume it should show. */
  canResumeFollowing() { return this.state.preferences.followAudio && this.state.followPaused }

  /** Resumes following, from the player or the reader's own control. */
  followAgain() {
    this.state.followPaused = false
    this.pauseAudioChapter = null
  }

  /** Brings the page holding the highlighted audio into view. */
  async showAudio() {
    const playback = this.playback
    if (!playback) return
    this.followAgain()
    if (this.state.chapters.some((chapter) => chapter.index === playback.chapterIndex)) this.state.chapterIndex = playback.chapterIndex
    if (!await this.refreshAudio({ audio: true })) await this.refresh({ audio: true })
    // A counter: asking again must scroll again.
    this.state.audioReveal = (this.state.audioReveal ?? 0) + 1
    this.notify()
  }

  /** Playback follows the selected book and its canonical EPUB chapter index. */
  async followAudio(playback) {
    if (playback.bookId !== this.state.bookId) return
    this.playback = playback
    const state = this.state
    if (state.preferences.followAudio) {
      // Only the reader's own action resumes following, never the narration moving on.
      if (state.followPaused) return (await this.refreshAudio()) ? undefined : this.refresh()
      if (state.chapters.some((chapter) => chapter.index === playback.chapterIndex)) state.chapterIndex = playback.chapterIndex
    }
    const audio = state.preferences.followAudio && !state.followPaused
    if (await this.refreshAudio({ audio })) return
    await this.refresh({ audio })
  }

  /** Layout identity: what repaginates the chapter. Narration is deliberately not part of it. */
  layoutKey(chapter) {
    const highlights = this.highlightStore?.(this.state.bookId)?.list(String(chapter.index)) ?? []
    return JSON.stringify([ this.state.bookId, chapter.index, this.state.preferences, this.state.query, highlights ])
  }

  /** Updates only the narration marks on the pages already laid out. False when a full refresh is due. */
  async refreshAudio({ audio = false } = {}) {
    if (!this.renderAudio || this.state.pdf || this.state.phase !== "ready" || !this.base) return false
    const chapter = this.document?.chapters.find((chapter) => chapter.index === this.state.chapterIndex)
    if (!chapter || this.base.key !== this.layoutKey(chapter)) return false
    const revision = this.revision
    const token = ++this.audioRevision
    let found
    try { found = await this.fetchAudio(chapter) } catch (error) { if (revision === this.revision && token === this.audioRevision) this.fail(error); return true }
    if (revision !== this.revision || token !== this.audioRevision) return true
    if (!found) return false
    this.state.result = this.withAudio(this.base.result, found)
    if (audio && found.audioMatch) this.state.pageIndex = found.audioMatch.pageIndex
    this.notify()
    return true
  }

  /** Null when the runtime cannot answer; the session then falls back to full renders. */
  async fetchAudio(chapter) {
    if (!this.playbackOn(chapter)) return { audioMatch: null, pages: [] }
    const found = await this.renderAudio(this.renderRequest(chapter, { audio: true }))
    if (!found) this.renderAudio = null
    return found
  }

  playbackOn(chapter) { return Boolean(this.playback && this.playback.chapterIndex === chapter.index && this.playback.segmentText) }

  withAudio(base, { audioMatch, pages }) {
    const painted = new Map(pages.map((page) => [ page.index, page ]))
    return { ...base, audioMatch: audioMatch ?? null, pages: base.pages.map((page, index) => painted.get(index) ?? page) }
  }

  async refresh({ search = false, audio = false, fragment = "" } = {}) {
    if (this.state.pdf) return this.refreshPdf({ audio })
    const chapter = this.document?.chapters.find((chapter) => chapter.index === this.state.chapterIndex)
    if (!chapter) {
      this.state.phase = this.document ? "empty" : this.book ? "loading" : "idle"
      this.state.result = null
      if (this.state.phase === "empty") this.cancelJourney()
      this.notify()
      return
    }
    const revision = ++this.revision
    const oldStart = this.state.result?.pages[this.state.pageIndex]?.start ?? 0
    this.state.phase = "loading"
    this.state.error = ""
    this.notify()
    try {
      const key = this.layoutKey(chapter)
      let base = await this.render(this.renderRequest(chapter, { audio: !this.renderAudio }))
      if (revision !== this.revision) return
      let result = base
      if (this.renderAudio && this.playbackOn(chapter)) {
        const found = await this.fetchAudio(chapter)
        if (revision !== this.revision) return
        if (found) result = this.withAudio(base, found)
        else { base = result = await this.render(this.renderRequest(chapter)); if (revision !== this.revision) return }
      }
      this.base = this.renderAudio ? { key, result: base } : null
      this.state.result = result
      this.state.matchIndex = Math.min(this.state.matchIndex, result.searchMatches.length - 1)
      this.state.phase = result.pages.length ? "ready" : "empty"
      const anchor = result.pages.findIndex((page) => page.start <= oldStart && page.end > oldStart)
      this.state.pageIndex = anchor >= 0 ? anchor : Math.min(this.state.pageIndex, Math.max(0, result.pages.length - 1))
      if (search) {
        this.state.matchIndex = result.searchMatches.length ? 0 : -1
        if (result.searchMatches.length) this.state.pageIndex = result.searchMatches[0].pageIndex
      }
      if (audio && result.audioMatch) this.state.pageIndex = result.audioMatch.pageIndex
      const target = result.anchors?.find((anchor) => anchor.id === fragment)
      if (target) {
        this.state.pageIndex = target.pageIndex
        this.state.anchorTarget = { id: target.id }
      }
      if (this.state.phase === "empty") this.cancelJourney()
      this.notify()
      // The subscriber applies the page and control state synchronously.
      if (revision === this.revision && this.journey) {
        this.latency.record(this.journey, "readable_content")
        this.latency.record(this.journey, "controls_usable")
        this.latency.finish(this.journey)
        this.journey = ""
      }
    } catch (error) {
      if (revision === this.revision) this.fail(error)
    }
  }

  renderRequest(chapter, { audio = true } = {}) {
    return {
      version: 1, html: chapter.html, css: chapter.css, text: chapter.text,
      preferences: this.state.preferences, searchText: this.state.query,
      highlights: (this.highlightStore?.(this.state.bookId)?.list(String(chapter.index)) ?? []).map(({ start, end }) => [ start, end ]),
      audioText: this.playback?.chapterIndex === chapter.index ? this.playback.segmentText ?? "" : "",
      audioSentence: this.playback?.chapterIndex === chapter.index ? this.playback.sentence : undefined,
    }
  }

  fail(error) {
    this.retryOpening = Boolean(this.journey)
    this.cancelJourney()
    this.state.phase = "error"
    this.state.error = String(error?.message ?? error)
    this.state.result = null
    this.notify()
  }
}
