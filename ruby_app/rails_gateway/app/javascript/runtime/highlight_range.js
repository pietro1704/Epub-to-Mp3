// Highlight ranges live on the whitespace-collapsed chapter text (code points), the same axis as
// "Play from here"; they map back onto DOM text nodes only to be painted.
import { selectionTarget } from "runtime/epub_selection"

const SPACE = /[ \t\n\r\f\v]/

export function selectionRange(chapterText, { before = "", selected = "" }) {
  const target = selectionTarget(chapterText, { before, selected })
  if (!target) return null
  const length = Array.from(selected.replace(/[ \t\n\r\f\v]+/g, " ").trim()).length
  return { start: target.textOffset, end: target.textOffset + length }
}

// Segments of raw text nodes ({ node, from, to } in UTF-16 offsets) covered by the collapsed [start, end).
export function domSegments(nodes, start, end) {
  const segments = []
  let position = 0
  let lastWasSpace = true
  nodes.forEach((text, node) => {
    let from = null
    let to = 0
    let offset = 0
    for (const char of text) {
      const next = offset + char.length
      let counted = false
      if (SPACE.test(char)) {
        if (!lastWasSpace) { counted = true; lastWasSpace = true }
      } else { counted = true; lastWasSpace = false }
      if (counted) {
        if (position >= start && position < end) { from ??= offset; to = next }
        position++
      } else if (from !== null && position < end) {
        to = next
      }
      offset = next
    }
    if (from !== null) segments.push({ node, from, to })
  })
  return segments
}

// The range of a selection in UTF-16 units of the raw chapter text, the axis the Rust reader paints
// highlights on (block separators are "\n" there and never reach the DOM selection).
export function chapterRange(chapterText, context) {
  const collapsed = selectionRange(chapterText, context)
  if (!collapsed) return null
  const starts = []
  const lengths = []
  let lastWasSpace = true
  let offset = 0
  for (const char of chapterText) {
    if (SPACE.test(char)) {
      if (!lastWasSpace) { starts.push(offset); lengths.push(char.length) }
      lastWasSpace = true
    } else {
      starts.push(offset)
      lengths.push(char.length)
      lastWasSpace = false
    }
    offset += char.length
  }
  const last = collapsed.end - 1
  if (starts[collapsed.start] === undefined || starts[last] === undefined) return null
  return { start: starts[collapsed.start], end: starts[last] + lengths[last] }
}
