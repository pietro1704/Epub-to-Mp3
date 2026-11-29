import { findInPages, firstPage, locatePassage, textFromPage } from "runtime/pdf_passage"

export { firstPage }

/** Enough text for the player to recognise the first audio chunk of a page. */
const PAGE_TEXT_LIMIT = 4000

/** The PDF half of ReaderSession: visible pages, narrated passage, follow and listen target. */
export class PdfListening {
  constructor() { this.reset() }

  reset() {
    this.pages = new Map()
    this.visible = []
    this.current = 1
    this.revealId = this.revealId ?? 0
  }

  setPageText(page, items) { this.pages.set(page, items) }

  setVisible(pages, current = Math.min(...pages)) {
    this.visible = pages
    this.current = current
  }

  /** The chapter that narrates `page`: the last one starting at or before it. */
  chapterAt(chapters, page) {
    return chapters.filter((chapter) => firstPage(chapter) !== null && firstPage(chapter) <= page).at(-1) ?? null
  }

  /** Where "listen from this page" starts; textless pages are passed over, as on iOS. */
  listenTarget(chapters) {
    let page = this.current
    while (this.pages.get(page)?.every((item) => !item.trim())) page++
    const items = this.pages.get(page)
    const chapter = items && this.chapterAt(chapters, page)
    const pageText = chapter && textFromPage(items, chapter.text)
    return pageText ? { chapterIndex: chapter.index, pageText: pageText.slice(0, PAGE_TEXT_LIMIT) } : null
  }

  locate(chapters, playback) {
    const position = chapters.findIndex((chapter) => chapter.index === playback?.chapterIndex)
    const from = firstPage(chapters[position])
    if (from === null || !playback.segmentText) return null
    const next = firstPage(chapters[position + 1])
    // Two outline entries may share a page.
    return locatePassage(this.pages, playback.segmentText, from, next === null ? Infinity : Math.max(next, from + 1))
  }

  find(query) { return findInPages(this.pages, query) }

  isVisible(match) { return Boolean(match?.some((part) => this.visible.includes(part.page))) }

  /**
   * A scroll request for the view; the id tells a repeated request from a handled one.
   * `target` is what to bring into view: the narration (default), a search match or the page top.
   */
  reveal(page, target = "narration") { return { page, target, id: ++this.revealId } }
}
