const SCALE = 1.25

/**
 * Draws every page of a PDF as a canvas with a selectable text layer, locally in the
 * browser. `current()` goes false once the reader moved to another book.
 */
export async function renderPdf(container, file, workerSrc, current) {
  // Loaded only when a PDF opens, so the EPUB reader never depends on pdf.js.
  const pdfjs = await import("pdfjs")
  pdfjs.GlobalWorkerOptions.workerSrc = workerSrc
  container.replaceChildren()
  const pdf = await pdfjs.getDocument({ data: new Uint8Array(await file.arrayBuffer()) }).promise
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
      await new pdfjs.TextLayer({ textContentSource: page.streamTextContent(), container: text, viewport }).render()
    }
  } finally {
    await pdf.destroy()
  }
}
