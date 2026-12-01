// "Continue audio" must bring the narrated passage into view, not only turn to its page: a
// page with images, lists or tables is taller than the window.
import test from "node:test"
import assert from "node:assert/strict"
import { ReaderSession } from "../app/javascript/runtime/reader_session.js"
import { audioRevealer } from "../app/javascript/runtime/audio_reveal.js"
import { DEFAULT_READER_PREFS } from "../app/javascript/runtime/reader_preferences.js"

const document = { bookTitle: "Book", chapters: [ { index: "1", name: "One", text: "A B" } ] }
const layout = {
  version: 1, offsetUnit: "utf16", text: "A\nB", css: "",
  pages: [ { html: "<p>A</p>", start: 0, end: 2 }, { html: "<img><ul><li><mark data-reader-audio>B</mark></li></ul>", start: 2, end: 3 } ],
  searchMatches: [], audioMatch: { start: 2, end: 3, pageIndex: 1 }, anchors: [],
}
const root = (scrolls) => ({ querySelector: (selector) => selector === "[data-reader-audio]" ? { scrollIntoView: (options) => scrolls.push(options) } : null })

test("continuing the audio scrolls to the narrated passage once", async () => {
  const session = new ReaderSession({ inspect: async () => document, render: async () => layout,
    preferences: { ...DEFAULT_READER_PREFS, followAudio: false }, savePreferences: () => {} })
  const scrolls = []
  const reveal = audioRevealer()
  session.subscribe((state) => { if (state.phase === "ready") reveal(root(scrolls), state.audioReveal) })
  await session.open({ id: "book", file: new File([ "source" ], "book.epub") })
  await session.followAudio({ bookId: "book", chapterIndex: "1", segmentText: "B" })
  assert.equal(scrolls.length, 0, "narration alone does not scroll with follow off")

  await session.showAudio()
  assert.equal(session.state.pageIndex, 1)
  assert.deepEqual(scrolls, [ { block: "center" } ])

  await session.refresh()
  assert.equal(scrolls.length, 1, "a later render does not pull the view back")
  await session.showAudio()
  assert.equal(scrolls.length, 2)
})
