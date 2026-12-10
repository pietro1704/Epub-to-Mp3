// Print-dialog style chapter choice for the conversion form: "All chapters" or a From/To
// range of one chosen book's chapters. It reads and writes the chapters field's own text
// (1-based, "2" or "1-3", as selectChapters parses it), so the two always agree.

/**
 * "index title" for each chapter, with the index Rust's parser gave it ("2.1" for a nested
 * chapter); a chapter without one uses its 1-based position.
 * @param {{index?: string | number, name?: string}[]} chapters
 */
export function chapterRangeLabels(chapters) {
  return chapters.map((chapter, position) => {
    const index = String(chapter.index ?? "").trim()
    const name = String(chapter.name ?? "").trim()
    return `${index || position + 1} ${name}`.trim()
  })
}

/**
 * The picker's reading of the field: empty text is every chapter; text that names no
 * chapter of a `count`-chapter book is a range without bounds. Positions are zero-based.
 * @param {string} text
 * @param {number} count
 * @returns {{all: boolean, from: number | null, to: number | null}}
 */
export function chapterRangeFromText(text, count) {
  const trimmed = text.trim()
  if (!trimmed) return { all: true, from: null, to: null }
  const match = /^(\d+)(?:-(\d+))?$/.exec(trimmed)
  const start = match ? Number(match[1]) : 0
  const end = match ? Number(match[2] ?? match[1]) : 0
  if (!match || start < 1 || end < start || end > count) return { all: false, from: null, to: null }
  return { all: false, from: start - 1, to: end - 1 }
}

/** The field text for zero-based positions `from`..`to`. */
export function chapterRangeText(from, to) {
  return from === to ? `${from + 1}` : `${from + 1}-${to + 1}`
}

/**
 * The field text after one picker change. "Range" starts as the whole book; a From past To
 * moves To along, and a To is never before From.
 * @param {string} text
 * @param {number} count
 * @param {{all: boolean} | {from: number} | {to: number}} change
 */
export function chapterRangeChange(text, count, change) {
  if ("all" in change) return change.all ? "" : chapterRangeText(0, count - 1)
  const current = chapterRangeFromText(text, count)
  if ("from" in change) return chapterRangeText(change.from, Math.max(change.from, current.to ?? change.from))
  return chapterRangeText(Math.min(current.from ?? change.to, change.to), change.to)
}

/**
 * What the picker shows: its choices are the chapters of the single ready book, and it is
 * disabled until there is exactly one, since several books would each number differently.
 * @param {string} text
 * @param {{status: string, document?: {chapters?: object[]}}[]} books
 */
export function chapterRangeView(text, books) {
  const chapters = books.length === 1 && books[0].status === "ready" ? books[0].document?.chapters ?? [] : []
  const labels = chapterRangeLabels(chapters)
  const enabled = labels.length > 0
  const range = chapterRangeFromText(text, labels.length)
  return {
    enabled,
    all: range.all,
    from: range.from,
    to: range.to,
    listsEnabled: enabled && !range.all,
    options: labels.map((label, position) => ({ value: position, label, toDisabled: range.from !== null && position < range.from })),
  }
}
