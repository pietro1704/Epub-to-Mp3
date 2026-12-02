import { audioRevealer } from "runtime/audio_reveal"
import { Controller } from "@hotwired/stimulus"
import { readerSession } from "runtime/workspace_store"
import { readerFontScale, readerPreferences } from "runtime/reader_preferences"
import { selectionTarget } from "runtime/epub_selection"
import { chapterFootnotes } from "runtime/chapter_footnotes"
import { chapterRange } from "runtime/highlight_range"
import { highlightFor } from "runtime/highlights"
import { highlightsFor } from "runtime/workspace_store"
import { skippedPagesNotice } from "runtime/pdf_skipped_notice"
import { renderPdf, visiblePdfPages, paintPdfPassage, revealPdfPage, pdfTextAt } from "runtime/pdf_view"

// Turbo can replace the nonce meta tag while the initial HTTP document's CSP
// remains in force. This module shares that document's JS realm and lifetime.
const documentStyleNonce = document.querySelector('meta[name="csp-nonce"]')?.content ?? ""
const typographyFlags = { fontFamily: "overrideFontFamily", fontScale: "overrideFontScale", lineHeight: "overrideLineHeight" }
const fontFamilies = { sans: "Arial, sans-serif", serif: "Georgia, serif" }

/** Presentation only: book markup and all text mappings come from Rust. */
export default class extends Controller {
  static targets = [
    "inline", "dialog", "content", "title", "author", "chapters", "chapterRow", "chapterName",
    "loading", "error", "errorDetail", "empty", "article", "host", "previous", "next", "pageLabel",
    "skippedPages", "linkNotice", "linkPreview", "linkPreviewTitle", "linkPreviewText", "search", "matches", "previousMatch", "nextMatch", "preference", "popup", "exitPopup", "follow", "choice", "pdf", "pdfUnavailable",
    "ocr", "ocrStatus", "ocrStart", "word", "footnotes", "footnoteList", "footnoteEmpty", "highlightTools", "highlightButton", "removeHighlightButton", "noteButton", "listenBusy", "listenPreparing",
  ]
  static values = { page: String, matches: String, following: String, manual: String, stylesheet: String, pdfWorker: String,
    ocrOffer: String, ocrDownload: String, ocrRecognize: String, ocrInstalling: String,
    ocrReading: String, ocrDone: String, ocrError: String, skippedOne: String, skippedOther: String }

  connect() {
    // Audible audio, or a rejected conversion (shown by the form), ends the announced wait.
    this.heard = () => { this.listenPreparingTarget.hidden = true }
    document.addEventListener("player:listen-settled", this.heard)
    this.unsubscribe = readerSession.subscribe((state) => this.render(state))
  }
  disconnect() {
    document.removeEventListener("player:listen-settled", this.heard)
    this.unsubscribe?.()
    if (this.dialogTarget.open) this.dialogTarget.close()
  }

  selectChapter(event) { readerSession.selectChapter(event.currentTarget.dataset.chapterIndex) }
  previous() { this.turn(-1) }
  next() { this.turn(1) }
  turn(delta) {
    if (readerSession.state.pdf) readerSession.turnPdfPage(delta)
    else readerSession.setPage(readerSession.state.pageIndex + delta)
  }
  search() { readerSession.search(this.searchTarget.value) }
  previousMatch() { readerSession.moveMatch(-1) }
  nextMatch() { readerSession.moveMatch(1) }
  requestListen(detail) {
    document.dispatchEvent(new CustomEvent("reader:listen", { detail }))
    this.listenBusyTarget.hidden = !detail.blocked
    this.listenPreparingTarget.hidden = !detail.preparing
  }
  listen() {
    const { bookId, chapterIndex } = readerSession.state
    this.requestListen({ bookId, chapterIndex })
  }
  // The choice appears only while the highlighted audio is not on the page being read.
  listenPage() {
    if (readerSession.audioOffPage()) { this.choiceTarget.hidden = false; return }
    this.playHere()
  }
  playHere() {
    this.choiceTarget.hidden = true
    this.pdfUnavailableTarget.hidden = true
    if (readerSession.state.pdf) return this.playPdfPage()
    const { bookId, chapterIndex } = readerSession.state
    const pageText = this.hostTarget.shadowRoot?.textContent ?? ""
    this.requestListen({ bookId, chapterIndex, pageText })
  }
  playPdfPage() {
    const target = readerSession.pdfListenTarget()
    if (!target) { this.pdfUnavailableTarget.hidden = false; return }
    const detail = { bookId: readerSession.state.bookId, ...target }
    this.requestListen(detail)
  }
  // A click or tap on page text offers to play from that word.
  pdfTouched(event) {
    const touched = pdfTextAt(event.clientX, event.clientY)
    this.wordDetail = touched && readerSession.pdfWordTarget(touched.page, touched.item, touched.offset)
    this.wordBook = readerSession.state.bookId
    this.wordTarget.hidden = !this.wordDetail
  }
  // Selecting text in a book page offers to play from the selected words.
  textSelected(event) {
    const root = this.hostTarget.shadowRoot
    const selection = (root?.getSelection ?? document.getSelection).call(root?.getSelection ? root : document)
    const range = selection?.rangeCount ? selection.getRangeAt(0) : null
    const { bookId, chapterIndex, chapters } = readerSession.state
    const chapter = chapters.find(entry => entry.index === chapterIndex)
    this.wordDetail = null
    if (range && !selection.isCollapsed && chapter && root?.contains(range.startContainer)) {
      const lead = document.createRange()
      lead.selectNodeContents(root)
      lead.setEnd(range.startContainer, range.startOffset)
      const target = selectionTarget(chapter.text, { before: lead.toString(), selected: selection.toString() })
      this.selectionLead = lead.toString()
      this.wordDetail = target && { chapterIndex, ...target }
      this.wordBook = bookId
    }
    this.wordTarget.hidden = !this.wordDetail
    this.updateHighlightTools(chapter, range && !selection.isCollapsed ? chapterRange(chapter?.text ?? "", { before: this.selectionLead ?? "", selected: selection.toString() }) : null, event)
  }

  // iPhone: a selection offers Highlight; a highlight (selected or tapped) offers Remove highlight and Add Note.
  updateHighlightTools(chapter, range, event) {
    this.selectedRange = range
    const { bookId, chapterIndex } = readerSession.state
    const list = chapter ? highlightsFor(bookId).list(String(chapterIndex)) : []
    const tapped = event?.composedPath?.()[0]?.closest?.("[data-reader-highlight]")
    this.activeHighlight = tapped ? list[Number(tapped.dataset.readerHighlight)] ?? null : highlightFor(list, range)
    this.highlightToolsTarget.hidden = !(range || this.activeHighlight)
    this.highlightButtonTarget.hidden = Boolean(this.activeHighlight) || !range
    this.removeHighlightButtonTarget.hidden = !this.activeHighlight
    this.noteButtonTarget.hidden = !this.activeHighlight
    this.noteButtonTarget.title = this.activeHighlight?.note ?? ""
  }

  highlight() {
    const { bookId, chapterIndex } = readerSession.state
    if (!this.selectedRange) return
    highlightsFor(bookId).add(String(chapterIndex), this.selectedRange.start, this.selectedRange.end)
    this.highlightToolsTarget.hidden = true
    readerSession.refresh()
  }
  removeHighlight() {
    if (!this.activeHighlight) return
    highlightsFor(readerSession.state.bookId).remove(this.activeHighlight.id)
    this.highlightToolsTarget.hidden = true
    readerSession.refresh()
  }
  addNote() {
    if (!this.activeHighlight) return
    const note = window.prompt(this.noteButtonTarget.dataset.placeholder, this.activeHighlight.note ?? "")
    if (note === null) return
    highlightsFor(readerSession.state.bookId).setNote(this.activeHighlight.id, note)
    this.noteButtonTarget.title = note.trim()
  }
  playWord() {
    this.wordTarget.hidden = true
    if (!this.wordDetail || this.wordBook !== readerSession.state.bookId) return
    const detail = { bookId: this.wordBook, ...this.wordDetail }
    this.requestListen(detail)
  }
  pdfScrolled() {
    const { pages, current } = visiblePdfPages(this.pdfTarget)
    readerSession.setPdfVisiblePages(pages, current)
  }
  recognize() { readerSession.recognizeScans() }
  syncFootnotes(state) {
    const { available, empty, entries } = chapterFootnotes(state.chapters.find(entry => entry.index === state.chapterIndex))
    this.footnotesTarget.hidden = !available || state.phase !== "ready"
    const items = entries.map(({ label, text }) => {
      const item = document.createElement("li")
      item.dataset.label = label
      item.textContent = `${label} ${text}`
      return item
    })
    this.footnoteListTarget.replaceChildren(...items)
    this.footnoteEmptyTarget.hidden = !empty
  }
  syncOcr(ocr) {
    this.ocrTarget.hidden = !ocr
    if (!ocr) return
    const text = this[`ocr${ocr.phase[0].toUpperCase()}${ocr.phase.slice(1)}Value`]
    const values = { current: ocr.page, total: ocr.total, detail: ocr.error ?? "" }
    const status = this.format(text, values)
    // Rewriting an unchanged status would make screen readers repeat it.
    if (this.ocrStatusTarget.textContent !== status) this.ocrStatusTarget.textContent = status
    this.ocrStartTarget.hidden = ocr.busy || ![ "offer", "error" ].includes(ocr.phase)
    this.ocrStartTarget.textContent = ocr.installed ? this.ocrRecognizeValue
      : this.format(this.ocrDownloadValue, { size: (ocr.bytes / 1_000_000).toFixed(1) })
  }
  continueAudio() { this.choiceTarget.hidden = true; readerSession.showAudio() }
  retry() { readerSession.retry() }
  close() { readerSession.close() }
  popup() { readerSession.setModal(true) }
  exitPopup() { readerSession.setModal(false) }
  cancelPopup(event) { event.preventDefault(); this.exitPopup() }

  preference(event) {
    const input = event.target
    const key = input.dataset.preference
    const value = input.type === "checkbox" ? input.checked : input.type === "range" ? Number(input.value) : input.value
    const preferences = { ...readerSession.state.preferences }
    if (key === "fontFamily" && value === "original") {
      preferences.overrideFontFamily = false
    } else {
      preferences[key] = value
      if (Object.hasOwn(typographyFlags, key)) preferences[typographyFlags[key]] = true
    }
    readerSession.setPreferences(readerPreferences(preferences))
  }

  restoreTypography() {
    readerSession.setPreferences({
      ...readerSession.state.preferences,
      overrideFontFamily: false, overrideFontScale: false, overrideLineHeight: false,
    })
  }

  keyDown(event) {
    if (event.target.closest("input, textarea, select") || event.target.isContentEditable || readerSession.state.phase !== "ready") return
    if (event.key === "ArrowLeft" || event.key === "ArrowRight") {
      event.preventDefault()
      event.key === "ArrowLeft" ? this.previous() : this.next()
    }
  }

  followLink(event) {
    const anchor = event.composedPath().find((node) => node instanceof Element && node.matches("a[data-reader-chapter], a[data-reader-missing]"))
    if (!anchor) return
    event.preventDefault()
    readerSession.followLink(anchor.dataset.readerChapter, anchor.dataset.readerFragment ?? "")
  }
  goToLink() {
    readerSession.goToLink()
    this.articleTarget.focus({ preventScroll: true })
  }
  dismissLinkPreview() {
    readerSession.dismissLinkPreview()
    this.articleTarget.focus({ preventScroll: true })
  }
  dismissLinkNotice() {
    readerSession.dismissLinkNotice()
    this.articleTarget.focus({ preventScroll: true })
  }

  format(template, values) {
    return template.replace(/\{(\w+)\}/g, (match, key) => values[key] ?? match)
  }

  // The PDF is drawn once per opened book; later state changes leave its pages alone.
  renderPdfPages(state) {
    this.pdfTarget.hidden = !state.pdf
    if (!state.pdf || this.pdfFile === state.pdf) return
    this.pdfFile = state.pdf
    const current = () => this.pdfFile === state.pdf
    const drawn = (page, items) => { this.pdfScrolled(); readerSession.setPdfPageText(page, items) }
    renderPdf(this.pdfTarget, state.pdf, this.pdfWorkerValue, current, drawn).catch((error) => {
      if (!current()) return
      this.pdfTarget.dataset.pdfState = "failed"
      readerSession.fail(error)
    })
  }

  followPdf(state) {
    const words = (page) => readerSession.ocrWords(page)
    paintPdfPassage(this.pdfTarget, state.pdfMatch, "narration", words)
    paintPdfPassage(this.pdfTarget, state.pdfSearch?.match, "found", words)
    const reveal = state.pdfReveal
    // A page not drawn yet is revealed on the render that follows its drawing.
    if (!reveal || reveal.id === this.revealedPdf) return
    if (revealPdfPage(this.pdfTarget, reveal.page, reveal.target)) this.revealedPdf = reveal.id
  }

  render(state) {
    this.element.hidden = !state.bookId
    if (!state.bookId) {
      this.syncPopup(false)
      this.hostTarget.shadowRoot?.replaceChildren()
      this.renderedHtml = undefined
      this.openedBookId = null
      this.pdfFile = null
      paintPdfPassage(this.pdfTarget, null)
      paintPdfPassage(this.pdfTarget, null, "found")
      this.pdfTarget.replaceChildren()
      delete this.pdfTarget.dataset.pdfState
      return
    }
    this.titleTarget.textContent = state.title
    this.authorTarget.textContent = state.author
    this.loadingTarget.hidden = state.phase !== "loading"
    this.errorTarget.hidden = state.phase !== "error"
    this.errorDetailTarget.textContent = state.error
    this.emptyTarget.hidden = state.phase !== "empty"
    this.linkNoticeTarget.hidden = !state.linkUnavailable
    this.linkPreviewTarget.hidden = !state.linkPreview
    this.linkPreviewTitleTarget.textContent = state.linkPreview?.title ?? ""
    this.linkPreviewTextTarget.textContent = state.linkPreview?.text ?? ""
    this.articleTarget.hidden = state.phase !== "ready" || Boolean(state.pdf)
    this.renderPdfPages(state)
    this.syncOcr(state.pdfOcr)
    this.syncFootnotes(state)
    const skipped = state.pdf ? skippedPagesNotice(state.skippedPages, this.skippedOneValue, this.skippedOtherValue) : ""
    this.skippedPagesTarget.textContent = skipped
    this.skippedPagesTarget.hidden = !skipped
    if (state.pdf) this.followPdf(state)
    else this.pdfUnavailableTarget.hidden = true
    this.element.setAttribute("aria-busy", String(state.phase === "loading"))
    this.syncChapters(state)
    const chapter = state.chapters.find((chapter) => chapter.index === state.chapterIndex)
    this.chapterNameTarget.textContent = chapter?.name ?? ""
    const total = state.pdf ? state.pdfPageCount : state.result?.pages.length ?? 0
    const position = state.pdf ? state.pdfPage - 1 : state.pageIndex
    this.pageLabelTarget.textContent = this.format(this.pageValue, { current: total ? position + 1 : 0, total })
    this.previousTarget.disabled = state.phase !== "ready" || position <= 0
    this.nextTarget.disabled = state.phase !== "ready" || position >= total - 1
    const matches = (state.pdf ? state.pdfSearch?.total : state.result?.searchMatches.length) ?? 0
    this.matchesTarget.textContent = this.format(this.matchesValue, { current: state.matchIndex < 0 ? 0 : state.matchIndex + 1, total: matches })
    this.previousMatchTarget.disabled = this.nextMatchTarget.disabled = !matches || state.phase !== "ready"
    if (this.searchTarget.value !== state.query) this.searchTarget.value = state.query
    const preferences = state.preferences
    for (const input of this.preferenceTargets) {
      const key = input.dataset.preference
      const value = key === "fontFamily" && !preferences.overrideFontFamily ? "original" : preferences[key]
      if (input.type === "checkbox") input.checked = value
      else input.value = value
    }
    this.followTarget.textContent = state.preferences.followAudio && !state.followPaused ? this.followingValue : this.manualValue
    this.contentTarget.dataset.theme = state.preferences.theme
    this.hostTarget.style.setProperty("--reader-font-scale", readerFontScale(preferences))
    this.hostTarget.style.setProperty("--reader-line-height", preferences.overrideLineHeight ? preferences.lineHeight : "")
    this.hostTarget.style.setProperty("--reader-heading-line-height", preferences.overrideLineHeight ? "1.2" : "")
    this.hostTarget.style.setProperty("--reader-font-family", preferences.overrideFontFamily ? fontFamilies[preferences.fontFamily] : "")
    this.articleTarget.style.setProperty("--reader-width", `${state.preferences.widthRem}rem`)
    this.articleTarget.style.setProperty("--reader-margin", `${state.preferences.marginPx}px`)
    if (state.phase === "ready" && !state.pdf) this.renderPage(state)
    this.syncPopup(state.modal)
    if (state.phase === "ready") this.showAnchor(state.anchorTarget)
    if (state.phase === "ready" && !state.pdf) (this.revealAudio ??= audioRevealer())(this.hostTarget.shadowRoot, state.audioReveal)
    if (state.phase === "ready" && this.openedBookId !== state.bookId) {
      this.openedBookId = state.bookId
      if (!state.modal) {
        this.element.scrollIntoView({ block: "start" })
        ;(state.pdf ? this.pdfTarget : this.articleTarget).focus({ preventScroll: true })
      }
    }
  }

  syncChapters(state) {
    // Preserve focus when only the selected chapter or loading state changes.
    const identity = JSON.stringify(state.chapters.map(({ index, name }) => [index, name]))
    if (identity !== this.chapterIdentity) {
      this.chapterIdentity = identity
      this.chaptersTarget.replaceChildren(...state.chapters.map((chapter) => {
        const button = this.chapterRowTarget.content.firstElementChild.cloneNode(true)
        button.dataset.chapterIndex = chapter.index
        button.textContent = chapter.name
        return button
      }))
    }
    for (const button of this.chaptersTarget.children) {
      button.setAttribute("aria-current", String(button.dataset.chapterIndex === String(state.chapterIndex)))
    }
  }

  renderPage(state) {
    const html = state.result.pages[state.pageIndex]?.html ?? ""
    const css = state.result.css
    const shadow = this.hostTarget.shadowRoot ?? this.hostTarget.attachShadow({ mode: "open" })
    if (html !== this.renderedHtml || css !== this.renderedCss) {
      const stylesheet = document.createElement("link")
      stylesheet.rel = "stylesheet"
      stylesheet.href = this.stylesheetValue
      const style = document.createElement("style")
      style.nonce = documentStyleNonce
      style.textContent = css
      const article = document.createElement("div")
      article.className = "reader-root"
      article.innerHTML = html // Only reader_chapter_json_v1's sanitised output reaches this sink.
      shadow.replaceChildren(stylesheet, style, article)
      this.renderedHtml = html
      this.renderedCss = css
    }
    for (const mark of shadow.querySelectorAll("[data-reader-search]")) {
      mark.classList.toggle("is-current-search", mark.getAttribute("data-reader-search") === String(state.matchIndex))
    }
  }

  /** Brings a followed link's element into view once; pages longer than the window need it. */
  showAnchor(target) {
    if (!target || target === this.shownAnchor) return
    this.shownAnchor = target
    const id = CSS.escape(target.id)
    this.hostTarget.shadowRoot?.querySelector(`[id="${id}"], a[name="${id}"]`)?.scrollIntoView({ block: "start" })
  }

  syncPopup(open) {
    this.popupTarget.hidden = open
    this.exitPopupTarget.hidden = !open
    if (open && !this.dialogTarget.open) {
      this.dialogTarget.append(this.contentTarget)
      this.dialogTarget.showModal()
    } else if (!open && this.dialogTarget.open) {
      this.inlineTarget.append(this.contentTarget)
      this.dialogTarget.close()
      if (!this.element.hidden) this.popupTarget.focus()
    }
  }
}
