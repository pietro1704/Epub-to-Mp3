// What the reader's Footnotes tool shows for a chapter, as on iPhone: the tool is always there for an
// open chapter (an empty chapter shows "No footnotes in this chapter."), and notes are listed in
// reading order labelled by their reference.
export function chapterFootnotes(chapter) {
  if (!chapter) return { available: false, empty: false, entries: [] }
  const entries = (chapter.footnotes ?? [])
    .filter(note => typeof note?.text === "string" && note.text.trim())
    .map(note => ({ label: note.number || "•", text: note.text.trim() }))
  return { available: true, empty: entries.length === 0, entries }
}
