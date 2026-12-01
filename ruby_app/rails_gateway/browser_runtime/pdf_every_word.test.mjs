import test from "node:test"
import assert from "node:assert/strict"
import { ReaderSession } from "../app/javascript/runtime/reader_session.js"
import { DEFAULT_READER_PREFS } from "../app/javascript/runtime/reader_preferences.js"

// PDF-PLAY-FROM-HERE-WORD-ERROR: every word of a text page must start playback, including names,
// punctuation next to the word, a hyphenated line break and a ligature in the page text layer.
const chapter = "Mariana Oyelaran-Smith said: “Hello, world!” The office staff’s final plan (draft) was ready; nothing else."
const items = [ "Mariana Oyelaran-Smith said: “Hello,", "world!” The oﬃce staﬀ’s ﬁnal plan (dra-", "ft) was ready; nothing else." ]

const open = async () => {
  const session = new ReaderSession({ inspect: async () => assert.fail("EPUB"), render: async () => assert.fail("EPUB"),
    inspectPdf: async () => ({ bookTitle: "Synthetic", chapters: [ { index: "1", name: "First", sourcePath: "page-1", text: chapter } ] }),
    preferences: { ...DEFAULT_READER_PREFS, followAudio: true }, savePreferences: () => {} })
  await session.open({ id: "pdf", file: new File([ "%PDF" ], "book.pdf") })
  session.setPdfPageText(1, items)
  session.setPdfVisiblePages([ 1 ])
  return session
}

test("every touched word of a text page starts playback", async () => {
  const session = await open()
  const failures = []
  items.forEach((text, item) => {
    for (const match of text.matchAll(/\S+/g)) {
      for (const offset of [ match.index, match.index + Math.floor(match[0].length / 2), match.index + match[0].length - 1 ]) {
        const target = session.pdfWordTarget(1, item, offset)
        if (!target?.pageText) failures.push(`${item}:${offset} ${JSON.stringify(match[0])}`)
      }
    }
  })
  assert.deepEqual(failures, [])
})
