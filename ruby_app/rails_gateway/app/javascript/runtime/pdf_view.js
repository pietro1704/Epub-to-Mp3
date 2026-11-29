const SCALE = 1.25

/**
 * Draws every page of a PDF as a canvas with a selectable text layer, locally in the
 * browser. `current()` goes false once the reader moved to another book.
 */
export async function renderPdf(container, file, workerSrc, current, drawn) {
  // Loaded only when a PDF opens, so the EPUB reader never depends on pdf.js.
  const pdfjs = await import("pdfjs")
  pdfjs.GlobalWorkerOptions.workerSrc = workerSrc
  container.replaceChildren()
  const task = pdfjs.getDocument({ data: new Uint8Array(await file.arrayBuffer()) })
  const pdf = await task.promise
  try {
    for (let number = 1; number <= pdf.numPages && current(); number++) {
      const page = await pdf.getPage(number)
      const viewport = page.getViewport({ scale: SCALE })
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
      text.style.setProperty("--total-scale-factor", String(SCALE))
      text.style.setProperty("--scale-factor", String(SCALE))
      wrapper.append(canvas, text)
      container.append(wrapper)
      await page.render({ canvas, viewport }).promise
      const layer = new pdfjs.TextLayer({ textContentSource: page.streamTextContent(), container: text, viewport })
      await layer.render()
      if (!current()) break
      // One span per text item, in the same order: what locates narrated text on the page.
      wrapper.textDivs = layer.textDivs
      drawn(number, layer.textContentItemsStr)
    }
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

/** Paints a located passage over the text layer. */
export function paintPdfPassage(container, match, kind = "narration") {
  const { name, mark } = HIGHLIGHTS[kind]
  for (const span of container.querySelectorAll(`[data-${mark}]`)) delete span.dataset[mark]
  const ranges = []
  for (const part of match ?? []) {
    const spans = container.querySelector(`.reader__pdf-page[data-page="${part.page}"]`)?.textDivs
    if (!spans) continue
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
