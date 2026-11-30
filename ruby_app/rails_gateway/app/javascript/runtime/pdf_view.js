const MAX_SCALE = 1.25

/** The largest scale, up to MAX_SCALE, at which the page fits inside the container. */
function fittingScale(container, page) {
  const style = getComputedStyle(container)
  const room = container.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight)
  return room > 0 ? Math.min(MAX_SCALE, room / page.getViewport({ scale: 1 }).width) : MAX_SCALE
}

/**
 * Draws every page of a PDF as a canvas with a selectable text layer, locally in the
 * browser. `current()` goes false once the reader moved to another book.
 * `data-pdf-state` on the container names the step in progress, and is `ready` once
 * every page is drawn, so a stalled load shows where it stopped.
 */
export async function renderPdf(container, file, workerSrc, current, drawn) {
  const reached = (state) => { if (current()) container.dataset.pdfState = state }
  reached("library")
  // Loaded only when a PDF opens, so the EPUB reader never depends on pdf.js.
  const pdfjs = await import("pdfjs")
  pdfjs.GlobalWorkerOptions.workerSrc = workerSrc
  container.replaceChildren()
  reached("document")
  const task = pdfjs.getDocument({ data: new Uint8Array(await file.arrayBuffer()) })
  const pdf = await task.promise
  try {
    for (let number = 1; number <= pdf.numPages && current(); number++) {
      reached(`page-${number}`)
      const page = await pdf.getPage(number)
      const scale = fittingScale(container, page)
      const viewport = page.getViewport({ scale })
      const wrapper = document.createElement("div")
      wrapper.className = "reader__pdf-page"
      wrapper.dataset.page = String(number)
      wrapper.style.width = `${viewport.width}px`
      wrapper.style.height = `${viewport.height}px`
      const canvas = document.createElement("canvas")
      canvas.width = Math.floor(viewport.width)
      canvas.height = Math.floor(viewport.height)
      const text = document.createElement("div")
      text.className = "reader__pdf-text"
      text.style.setProperty("--total-scale-factor", String(scale))
      text.style.setProperty("--scale-factor", String(scale))
      wrapper.append(canvas, text)
      container.append(wrapper)
      reached(`page-${number}-canvas`)
      await page.render({ canvas, viewport }).promise
      reached(`page-${number}-text`)
      const layer = new pdfjs.TextLayer({ textContentSource: page.streamTextContent(), container: text, viewport })
      await layer.render()
      if (!current()) break
      // One span per text item, in the same order: what locates narrated text on the page.
      wrapper.textDivs = layer.textDivs
      drawn(number, layer.textContentItemsStr)
    }
    reached("ready")
  } finally {
    // pdf.js 6 releases a document through its loading task; the document proxy has no destroy().
    await task.destroy()
  }
}

/** The pages on screen inside the scrolling container; `current` shows the most. */
export function visiblePdfPages(container) {
  const box = container.getBoundingClientRect()
  const pages = []
  let current, most = 0
  for (const wrapper of container.children) {
    const page = wrapper.getBoundingClientRect()
    const shown = Math.min(page.bottom, box.bottom) - Math.max(page.top, box.top)
    if (shown <= 0) continue
    pages.push(Number(wrapper.dataset.page))
    if (shown > most + 1) { most = shown; current = Number(wrapper.dataset.page) }
  }
  return { pages, current }
}

/** Each highlight has its own CSS name and marks the spans it touches with its own attribute. */
const HIGHLIGHTS = {
  narration: { name: "reader-narration", mark: "narrated" },
  found: { name: "reader-pdf-search", mark: "found" },
}

/** A scan has no spans to range over: its words are covered by boxes instead. */
function paintWordBoxes(wrapper, part, words, mark) {
  const percent = (fraction) => `${Math.round(fraction * 10000) / 100}%`
  for (const word of words) {
    if (word.start + word.length <= part.startOffset || word.start >= part.endOffset) continue
    const box = document.createElement("div")
    box.className = "reader__pdf-box"
    box.dataset[mark] = ""
    Object.assign(box.style, { left: percent(word.x), top: percent(1 - word.y - word.height),
      width: percent(word.width), height: percent(word.height) })
    wrapper.append(box)
  }
}

/** Paints a located passage over the text layer, or over a scan's recognised words. */
export function paintPdfPassage(container, match, kind = "narration", wordsOn = () => undefined) {
  const { name, mark } = HIGHLIGHTS[kind]
  for (const element of container.querySelectorAll(`[data-${mark}]`)) {
    if (element.className === "reader__pdf-box") element.remove()
    else delete element.dataset[mark]
  }
  const ranges = []
  for (const part of match ?? []) {
    const wrapper = container.querySelector(`.reader__pdf-page[data-page="${part.page}"]`)
    const spans = wrapper?.textDivs
    if (!spans) continue
    const words = wordsOn(part.page)
    if (words) { paintWordBoxes(wrapper, part, words, mark); continue }
    for (let item = part.startItem; item <= part.endItem; item++) {
      const node = spans[item]?.firstChild
      if (!node) continue
      spans[item].dataset[mark] = ""
      const range = document.createRange()
      range.setStart(node, item === part.startItem ? part.startOffset : 0)
      range.setEnd(node, item === part.endItem ? part.endOffset : node.length)
      ranges.push(range)
    }
  }
  if (!globalThis.Highlight || !CSS.highlights) return
  if (ranges.length) CSS.highlights.set(name, new Highlight(...ranges))
  else CSS.highlights.delete(name)
}

/** Scrolls only the PDF container, never the window, to a highlight on the page or to its top. */
export function revealPdfPage(container, number, kind = "narration") {
  const wrapper = container.querySelector(`.reader__pdf-page[data-page="${number}"]`)
  if (!wrapper?.textDivs) return false
  const target = HIGHLIGHTS[kind] && wrapper.querySelector(`[data-${HIGHLIGHTS[kind].mark}]`)
  const top = (target ?? wrapper).getBoundingClientRect().top - container.getBoundingClientRect().top
  container.scrollTop += top - (target ? container.clientHeight / 3 : 0)
  return true
}

/** The page, text item and UTF-16 offset of the character at a viewport point, or null. */
export function pdfTextAt(x, y) {
  const caret = document.caretPositionFromPoint?.(x, y)
  const range = caret ? null : document.caretRangeFromPoint?.(x, y)
  const node = caret?.offsetNode ?? range?.startContainer
  const span = node?.nodeType === Node.TEXT_NODE ? node.parentElement : null
  const wrapper = span?.closest(".reader__pdf-page")
  const item = wrapper?.textDivs?.indexOf(span) ?? -1
  return item < 0 ? null : { page: Number(wrapper.dataset.page), item, offset: caret?.offset ?? range.startOffset }
}
