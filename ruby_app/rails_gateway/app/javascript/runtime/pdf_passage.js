/**
 * Finds narrated text on pdf.js text-layer items. pdf.js and Rust extract text
 * separately, so only letters and digits are compared, as in Apple's PDFReadingAudioMap.
 */
const KEPT = /[\p{L}\p{N}]/u
// Shortest piece trusted on its own; anything shorter would match anywhere.
const ANCHOR = 20
// How far past its expected place a sentence is looked for when page furniture splits the passage.
const SPLIT_SLACK = 500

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
 * `sentence` (`[start, end)` in code points of `passage`) narrows the result to the spoken
 * sentence; the passage is found first, so an earlier repeat of a short sentence cannot win.
 */
export function locatePassage(pageItems, passage, from, to, sentence) {
  const wanted = fold(passage).value
  if (!wanted) return null
  const { text, starts } = foldPages(pageItems, from, to)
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
  if (start < 0) return null
  const [ at, size ] = (sentence && narrowed(text, passage, sentence, start, length)) || [ start, length ]
  return partsOf(starts, at, size)
}

/** `[start, length]` of the sentence inside the passage matched at `start`, or null. */
function narrowed(text, passage, [ first, end ], start, matched) {
  const characters = Array.from(passage)
  const before = fold(characters.slice(0, first).join("")).value.length
  const wanted = fold(characters.slice(first, end).join("")).value
  if (!wanted) return null
  if (before + wanted.length <= matched) return [ start + before, wanted.length ]
  const found = text.indexOf(wanted, start + Math.min(before, matched))
  return found >= 0 && found <= start + before + SPLIT_SLACK ? [ found, wanted.length ] : null
}

/** Every place `query` appears, in page order, ignoring case, accents, spacing and punctuation. */
export function findInPages(pageItems, query) {
  const wanted = fold(query).value
  if (!wanted) return []
  const { text, starts } = foldPages(pageItems, 1, Infinity)
  const matches = []
  for (let start = text.indexOf(wanted); start >= 0; start = text.indexOf(wanted, start + wanted.length)) {
    matches.push(partsOf(starts, start, wanted.length))
  }
  return matches
}

// Folding is the costly part and narration looks a passage up again for every sentence, so each
// page is folded once. A page drawn again brings a new items array.
const foldedPages = new WeakMap()

function foldPage(items) {
  let folded = foldedPages.get(items)
  if (!folded) {
    let text = ""
    const origin = []
    items.forEach((item, index) => {
      const { value, offsets } = fold(item)
      text += value
      for (const offset of offsets) origin.push({ item: index, offset })
    })
    foldedPages.set(items, folded = { text, origin })
  }
  return folded
}

/** The folded text of the pages `from` to `to` (exclusive) and where each page starts in it. */
function foldPages(pageItems, from, to) {
  let text = ""
  const starts = []
  for (const page of [ ...pageItems.keys() ].filter((page) => page >= from && page < to).sort((a, b) => a - b)) {
    const folded = foldPage(pageItems.get(page))
    starts.push({ page, start: text.length, origin: folded.origin })
    text += folded.text
  }
  return { text, starts }
}

function partsOf(starts, start, length) {
  const parts = []
  // The last page starting at or before `start`.
  let low = 0, high = starts.length - 1
  while (low < high) {
    const middle = (low + high + 1) >> 1
    if (starts[middle].start <= start) low = middle
    else high = middle - 1
  }
  for (let unit = start, index = low; unit < start + length; unit++) {
    while (unit >= starts[index].start + starts[index].origin.length) index++
    const { page, start: pageStart, origin } = starts[index]
    const { item, offset } = origin[unit - pageStart]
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

/**
 * The code point of `text` where the narration of `items` begins, or null. The longest
 * matching run is used, so a short phrase that also appears earlier does not win.
 */
export function narrationOffset(items, text, before = []) {
  const chapter = fold(text)
  const wanted = fold(items.join(" ")).value.slice(0, 200)
  let found = -1
  let low = Math.min(wanted.length, 8), high = wanted.length
  while (low && low <= high) {
    const middle = (low + high) >> 1
    const at = chapter.value.indexOf(wanted.slice(0, middle))
    if (at < 0) high = middle - 1
    else { found = at; low = middle + 1 }
  }
  if (found < 0) return null
  return converterOffset(text, chapter.offsets[closestInContext(chapter.value, wanted.slice(0, high), fold(before.join(" ")).value)])
}

/** The occurrence of `run` whose preceding text agrees longest with `shown`; the first on a tie. */
function closestInContext(text, run, shown) {
  let best = -1, score = -1
  for (let at = text.indexOf(run); at >= 0; at = text.indexOf(run, at + 1)) {
    let same = 0
    while (same < at && same < shown.length && text[at - 1 - same] === shown[shown.length - 1 - same]) same++
    if (same > score) { best = at; score = same }
  }
  return best
}

// The converter reads the chapter as converter_core::text::normalise_whitespace leaves it:
// ASCII whitespace runs become one space and the ends are trimmed.
const SPACES = /[ \t\n\r\f\v]+/g

/** The converter's code point offset for the word at UTF-16 offset `at` of `text`. */
function converterOffset(text, at) {
  const before = text.slice(0, at).replace(SPACES, " ").replace(/^ /, "")
  return Array.from(before).length
}
