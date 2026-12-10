/** Book link preview behaviour of the reader session. Methods are installed on ReaderSession.prototype. */
export class ReaderSessionLinks {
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
}
