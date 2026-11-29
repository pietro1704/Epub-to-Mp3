/**
 * Finds narrated text on pdf.js text-layer items. pdf.js and Rust extract text
 * separately, so only letters and digits are compared, as in Apple's PDFReadingAudioMap.
 */
const KEPT = /[\p{L}\p{N}]/u
// Shortest piece trusted on its own; anything shorter would match anywhere.
const ANCHOR = 20

/** Letters and digits of `text`, folded, each with its UTF-16 offset in the source. */
export function fold(text) {
  let value = ""
  const offsets = []
  let offset = 0
  for (const character of text) {
    for (const part of character.normalize("NFKD").toLowerCase()) {
      if (!KEPT.test(part)) continue
      value += part
      for (let unit = 0; unit < part.length; unit++) offsets.push(offset)
    }
    offset += character.length
  }
  return { value, offsets }
}

/**
 * Where `passage` sits on the pages `from` to `to` (exclusive), as one
 * `{page, startItem, startOffset, endItem, endOffset}` per page touched; null when absent.
 * When a running header splits the passage, the longest matching start is returned.
 */
export function locatePassage(pageItems, passage, from, to) {
  const wanted = fold(passage).value
  if (!wanted) return null
  const { text, origin } = foldPages(pageItems, from, to)
  let length = wanted.length
  let start = text.indexOf(wanted)
  if (start < 0) {
    let low = ANCHOR, high = wanted.length - 1
    while (low <= high) {
      const middle = (low + high) >> 1
      const found = text.indexOf(wanted.slice(0, middle))
      if (found < 0) high = middle - 1
      else { start = found; length = middle; low = middle + 1 }
    }
  }
  return start < 0 ? null : partsOf(origin, start, length)
}

/** Every place `query` appears, in page order, ignoring case, accents, spacing and punctuation. */
export function findInPages(pageItems, query) {
  const wanted = fold(query).value
  if (!wanted) return []
  const { text, origin } = foldPages(pageItems, 1, Infinity)
  const matches = []
  for (let start = text.indexOf(wanted); start >= 0; start = text.indexOf(wanted, start + wanted.length)) {
    matches.push(partsOf(origin, start, wanted.length))
  }
  return matches
}

/** The folded text of the pages `from` to `to` (exclusive) and where each unit of it came from. */
function foldPages(pageItems, from, to) {
  let text = ""
  const origin = []
  for (const page of [ ...pageItems.keys() ].filter((page) => page >= from && page < to).sort((a, b) => a - b)) {
    pageItems.get(page).forEach((item, index) => {
      const folded = fold(item)
      text += folded.value
      for (const offset of folded.offsets) origin.push({ page, item: index, offset })
    })
  }
  return { text, origin }
}

function partsOf(origin, start, length) {
  const parts = []
  for (const { page, item, offset } of origin.slice(start, start + length)) {
    let part = parts.at(-1)
    if (part?.page !== page) parts.push(part = { page, startItem: item, startOffset: offset })
    part.endItem = item
    part.endOffset = offset + 1
  }
  return parts
}

/** `text` from the first words of the page made of `items`, or null when they are not in it. */
export function textFromPage(items, text) {
  const chapter = fold(text)
  // A page may open with a running header or page number the narration leaves out.
  // A recognised scan is a single item, so lines are what gets skipped.
  const lines = items.flatMap((item) => item.split("\n")).filter((line) => line.trim())
  for (let first = 0; first < Math.min(lines.length, 5); first++) {
    const lead = fold(lines.slice(first).join(" ")).value.slice(0, ANCHOR)
    if (lead.length < Math.min(ANCHOR, 8)) continue
    const found = chapter.value.indexOf(lead)
    if (found >= 0) return text.slice(chapter.offsets[found])
  }
  return null
}

/** The first page of a chapter from Rust's `page-N` source path, or null. */
export function firstPage(chapter) {
  const match = /^page-(\d+)$/.exec(chapter?.sourcePath ?? "")
  return match ? Number(match[1]) : null
}
