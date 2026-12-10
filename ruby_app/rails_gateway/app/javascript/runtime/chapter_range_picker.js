// Print-dialog style chapter choice for the conversion form: "All chapters" or a From/To
// range of one chosen book's chapters. Always uses 1-based book numbering (including nested
// chapters such as "2.1"), delegating to Rust's WASM `chapter_range_json_v1` when available.

function chapterEntries(chapters) {
  return chapters.map((chapter, position) => {
    const rawIndex = chapter && "bookIndex" in chapter ? chapter.bookIndex : chapter?.index
    const index = rawIndex === undefined || rawIndex === null ? "" : String(rawIndex).trim()
    const name = String(chapter?.name ?? "").trim()
    return { index: index || String(position + 1), name, level: Number(chapter?.level ?? 0) || 0 }
  })
}

function splitTokens(trimmed) {
  if (trimmed.includes("..")) {
    const parts = trimmed.split("..")
    if (parts.length !== 2 || !parts[0].trim() || !parts[1].trim()) return { error: "malformed" }
    return { start: parts[0].trim(), end: parts[1].trim() }
  }
  const parts = trimmed.split(/[-–—]/)
  if (parts.length > 2) return { error: "malformed" }
  const first = parts[0].trim()
  if (parts.length === 1) return { start: first, end: null }
  const second = parts[1].trim()
  if (!first || !second) return { error: "malformed" }
  return { start: first, end: second }
}

function isZeroBased(token) {
  return token.toLowerCase().startsWith("position:") || (/^\d+$/.test(token) && Number(token) === 0)
}

function resolveBound(entries, selector, from, isStart, hasNumeric) {
  const exact = entries.findIndex((entry) => entry.index === selector)
  if (exact >= 0) return exact >= from ? exact : null
  const prefix = `${selector}.`
  let parent = null
  for (let i = 0; i < entries.length; i++) {
    if (entries[i].index.startsWith(prefix)) {
      parent = i
      if (isStart) break
    }
  }
  if (parent !== null) return parent >= from ? parent : null
  if (!hasNumeric && /^\d+$/.test(selector)) {
    const ordinal = Number(selector)
    if (ordinal >= 1 && ordinal <= entries.length) {
      const pos = ordinal - 1
      return pos >= from ? pos : null
    }
  }
  return null
}

/**
 * "index title" for each chapter, with the index Rust's parser gave it ("2.1" for a nested
 * chapter); a chapter without one uses its 1-based position.
 * @param {{index?: string | number, name?: string}[]} chapters
 */
export function chapterRangeLabels(chapters) {
  return chapterEntries(chapters).map(({ index, name }) => `${index} ${name}`.trim())
}

/**
 * Parses a typed 1-based book-numbered range against `chapters`, calling WASM
 * `chapter_range_json_v1` (`rule`) when available.
 * @param {{index?: string | number, bookIndex?: string | number, name?: string, level?: number}[]} chapters
 * @param {string | undefined} text
 * @param {{rule?: (request: object) => any}} [options]
 * @returns {{all: boolean, start: number | null, end: number | null, text: string, error: string | null}}
 */
export function parseBookChapterRange(chapters, text, { rule } = {}) {
  const trimmed = String(text ?? "").trim()
  if (!trimmed) return { all: true, start: null, end: null, text: "", error: null }
  const entries = chapterEntries(chapters)
  if (typeof rule === "function") {
    try {
      const reply = rule({ chapters: entries, text: trimmed })
      if (reply && typeof reply === "object") {
        return {
          all: Boolean(reply.all),
          start: typeof reply.start === "number" ? reply.start : null,
          end: typeof reply.end === "number" ? reply.end : null,
          text: String(reply.text ?? ""),
          error: reply.error ?? null,
        }
      }
    } catch { /* fall through to pure mirror */ }
  }
  const split = splitTokens(trimmed)
  if (split.error) return { all: false, start: null, end: null, text: trimmed, error: "Invalid chapter range." }
  if (isZeroBased(split.start) || (split.end !== null && isZeroBased(split.end))) {
    return { all: false, start: null, end: null, text: trimmed, error: "Chapter numbers start at 1." }
  }
  if (!entries.length) {
    if (!/^\d+$/.test(split.start) || (split.end !== null && !/^\d+$/.test(split.end))) {
      return { all: false, start: null, end: null, text: trimmed, error: "Invalid chapter range." }
    }
    const startNum = Number(split.start)
    const endNum = split.end === null ? startNum : Number(split.end)
    if (startNum < 1 || endNum < startNum) {
      return { all: false, start: null, end: null, text: trimmed, error: "Invalid chapter range." }
    }
    return { all: false, start: startNum - 1, end: endNum - 1, text: startNum === endNum ? `${startNum}` : `${startNum}-${endNum}`, error: null }
  }
  const hasNumeric = entries.some((entry) => /^\d/.test(entry.index))
  const first = resolveBound(entries, split.start, 0, true, hasNumeric)
  if (first === null) return { all: false, start: null, end: null, text: trimmed, error: "Invalid chapter range." }
  const last = resolveBound(entries, split.end ?? split.start, first, false, hasNumeric)
  if (last === null) return { all: false, start: null, end: null, text: trimmed, error: "Invalid chapter range." }
  const startLabel = entries[first].index
  const endLabel = entries[last].index
  return { all: false, start: first, end: last, text: first === last ? startLabel : `${startLabel}-${endLabel}`, error: null }
}

/**
 * The picker's reading of the field: empty text is every chapter; text that names no
 * chapter of the book is a range without bounds. Positions are zero-based.
 * @param {string} text
 * @param {number | {index?: string | number, name?: string}[]} chaptersOrCount
 * @param {{rule?: (request: object) => any}} [options]
 * @returns {{all: boolean, from: number | null, to: number | null}}
 */
export function chapterRangeFromText(text, chaptersOrCount, options = {}) {
  const trimmed = text.trim()
  if (!trimmed) return { all: true, from: null, to: null }
  const chapters = Array.isArray(chaptersOrCount)
    ? chaptersOrCount
    : Array.from({ length: chaptersOrCount }, (_, i) => ({ index: String(i + 1), name: "" }))
  const parsed = parseBookChapterRange(chapters, trimmed, options)
  if (parsed.error || parsed.start === null || parsed.end === null || parsed.end >= chapters.length) {
    return { all: false, from: null, to: null }
  }
  return { all: false, from: parsed.start, to: parsed.end }
}

/**
 * The field text for zero-based positions `from`..`to` using book numbering.
 * @param {number} from
 * @param {number} to
 * @param {{index?: string | number, name?: string}[]} [chapters]
 * @param {{rule?: (request: object) => any}} [options]
 */
export function chapterRangeText(from, to, chapters, { rule } = {}) {
  if (Array.isArray(chapters) && chapters.length > 0) {
    const entries = chapterEntries(chapters)
    if (typeof rule === "function") {
      try {
        const reply = rule({ chapters: entries, from, to })
        if (reply && !reply.error && typeof reply.text === "string") return reply.text
      } catch { /* fall through to pure mirror */ }
    }
    if (from >= 0 && to >= from && to < entries.length) {
      const startLabel = entries[from].index
      const endLabel = entries[to].index
      return from === to ? startLabel : `${startLabel}-${endLabel}`
    }
  }
  return from === to ? `${from + 1}` : `${from + 1}-${to + 1}`
}

/**
 * The field text after one picker change. "Range" starts as the whole book; a From past To
 * moves To along, and a To is never before From.
 * @param {string} text
 * @param {number | {index?: string | number, name?: string}[]} chaptersOrCount
 * @param {{all: boolean} | {from: number} | {to: number}} change
 * @param {{rule?: (request: object) => any}} [options]
 */
export function chapterRangeChange(text, chaptersOrCount, change, options = {}) {
  const chapters = Array.isArray(chaptersOrCount) ? chaptersOrCount : undefined
  const count = chapters ? chapters.length : chaptersOrCount
  if ("all" in change) return change.all ? "" : chapterRangeText(0, count - 1, chapters, options)
  const current = chapterRangeFromText(text, chapters ?? count, options)
  if ("from" in change) return chapterRangeText(change.from, Math.max(change.from, current.to ?? change.from), chapters, options)
  return chapterRangeText(Math.min(current.from ?? change.to, change.to), change.to, chapters, options)
}

/**
 * What the picker shows: its choices are the chapters of the single ready book, and it is
 * disabled until there is exactly one, since several books would each number differently.
 * @param {string} text
 * @param {{status: string, document?: {chapters?: object[]}}[]} books
 * @param {{rule?: (request: object) => any}} [options]
 */
export function chapterRangeView(text, books, options = {}) {
  const chapters = books.length === 1 && books[0].status === "ready" ? books[0].document?.chapters ?? [] : []
  const labels = chapterRangeLabels(chapters)
  const enabled = labels.length > 0
  const range = chapterRangeFromText(text, chapters, options)
  return {
    enabled,
    all: range.all,
    from: range.from,
    to: range.to,
    listsEnabled: enabled && !range.all,
    chapters,
    options: labels.map((label, position) => ({ value: position, label, toDisabled: range.from !== null && position < range.from })),
  }
}
