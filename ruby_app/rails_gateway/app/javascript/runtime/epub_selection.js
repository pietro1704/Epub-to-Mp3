// Where "Play from here" starts for text selected in an EPUB chapter, as on iPhone: the narration
// begins at the selected words. The offset counts code points in the whitespace-collapsed chapter
// text, the same convention as the PDF word target, so the converter can start the audio there.
const PAGE_TEXT_LIMIT = 4000
const NEEDLE = 80
const collapse = value => value.replace(/[ \t\n\r\f\v]+/g, " ")

export function selectionTarget(chapterText, { before = "", selected = "" }) {
  const spoken = collapse(chapterText).replace(/^ /, "")
  const needle = collapse(selected).trim().slice(0, NEEDLE)
  if (!needle) return null
  const context = collapse(before).replace(/^ /, "")
  let best = null
  for (let at = spoken.indexOf(needle); at !== -1; at = spoken.indexOf(needle, at + 1)) {
    // Longest shared tail of the text before the selection wins; ties keep the earliest match.
    let shared = 0
    while (shared < context.length && shared < at && spoken[at - 1 - shared] === context[context.length - 1 - shared]) shared++
    if (!best || shared > best.shared) best = { at, shared }
  }
  if (!best) return null
  const textOffset = Array.from(spoken.slice(0, best.at)).length
  return { textOffset, pageText: Array.from(spoken.slice(best.at)).slice(0, PAGE_TEXT_LIMIT).join("") }
}
