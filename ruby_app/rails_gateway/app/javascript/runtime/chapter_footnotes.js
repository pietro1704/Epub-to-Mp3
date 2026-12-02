// What the reader's Footnotes tool shows for a chapter, as on iPhone: the tool is available only
// when the chapter has notes, which are listed in reading order labelled by their reference.
export function chapterFootnotes(chapter) {
  const entries = (chapter?.footnotes ?? [])
    .filter(note => typeof note?.text === "string" && note.text.trim())
    .map(note => ({ label: note.number || "•", text: note.text.trim() }))
  return { available: entries.length > 0, entries }
}
