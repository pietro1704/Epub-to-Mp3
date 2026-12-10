import test from "node:test"
import assert from "node:assert/strict"
import { ReaderSession } from "../app/javascript/runtime/reader_session.js"
import { DEFAULT_READER_PREFS } from "../app/javascript/runtime/reader_preferences.js"

// Narration follow must paginate a chapter once per layout and only swap the pages the sentence paints.
const document = { bookTitle: "Book", chapters: [ { index: "1", name: "First", text: "x" }, { index: "2", name: "Second", text: "y" } ] }
const pages = [ "<p>One.</p>", "<p>Two.</p>", "<p>Three.</p>" ].map((html, i) => ({ html, start: i * 10, end: i * 10 + 10 }))
const layout = { version: 1, offsetUnit: "utf16", text: "x", css: "", pages, searchMatches: [], audioMatch: null, anchors: [] }

// A fake WASM: a full pagination call, and a narration call that paints one page.
const harness = (options = {}) => {
  const calls = { paginate: [], audio: [], phases: [] }
  const session = new ReaderSession({
    inspect: async () => document, preferences: { ...DEFAULT_READER_PREFS, followAudio: true }, savePreferences: () => {},
    render: async (request) => {
      calls.paginate.push(request)
      const marked = request.audioText ? pages.map((page, i) => i === 1 ? { ...page, html: "<p><mark data-reader-audio>Two.</mark></p>" } : page) : pages
      return { ...layout, pages: marked, audioMatch: request.audioText ? { start: 10, end: 14, pageIndex: 1 } : null }
    },
    renderAudio: async (request) => {
      calls.audio.push(request)
      const page = request.audioSentence?.[0] === 0 ? 0 : 1
      return { version: 1, audioMatch: { start: page * 10, end: page * 10 + 4, pageIndex: page },
        pages: [ { index: page, html: `<p><mark data-reader-audio>${page}</mark></p>`, start: page * 10, end: page * 10 + 10 } ] }
    },
    ...options,
  })
  session.subscribe((state) => calls.phases.push(state.phase))
  return { session, calls }
}
const book = { id: "book", file: new File([ "s" ], "book.epub") }
const play = (session, n) => session.followAudio({ bookId: "book", chapterIndex: "1", segmentText: `Segment ${n}.`, sentence: [ n, n + 5 ] })

test("N highlight updates paginate the chapter once and never leave the ready phase", async () => {
  const { session, calls } = harness()
  await session.open(book)
  const opened = calls.phases.length
  const paginations = calls.paginate.length
  for (let n = 1; n <= 12; n++) await play(session, n)
  assert.equal(calls.paginate.length - paginations <= 1, true, "at most the first narration paginates; none per sentence")
  assert.deepEqual(calls.phases.slice(opened).filter((phase) => phase !== "ready"), [], "the article is never blanked")
})

test("a sentence that moves off the page turns the page and unmarks the old one", async () => {
  const { session } = harness()
  await session.open(book)
  await play(session, 5)
  assert.equal(session.state.pageIndex, 1)
  assert.match(session.state.result.pages[1].html, /data-reader-audio/)
  await play(session, 0)
  assert.equal(session.state.pageIndex, 0)
  assert.match(session.state.result.pages[0].html, /data-reader-audio/)
  assert.equal(session.state.result.pages[1].html, pages[1].html, "the previous sentence page is unmarked")
})

test("a layout change paginates again and narration afterwards reuses that layout", async () => {
  const { session, calls } = harness()
  await session.open(book)
  await play(session, 1)
  const before = calls.paginate.length
  await session.setPreferences({ ...session.state.preferences, fontScale: 1.3 })
  assert.equal(calls.paginate.length > before, true)
  const relaid = calls.paginate.length
  await play(session, 2)
  await play(session, 3)
  assert.equal(calls.paginate.length, relaid)
})

test("clearing the narration restores the pages without a loading phase or pagination", async () => {
  const { session, calls } = harness()
  await session.open(book)
  const playback = { bookId: "book", chapterIndex: "1", segmentText: "Seg.", sentence: [ 1, 3 ] }
  await session.followAudio(playback)
  const paginations = calls.paginate.length
  calls.phases.length = 0
  await session.clearAudio(playback)
  assert.equal(calls.paginate.length, paginations)
  assert.equal(calls.phases.includes("loading"), false)
  assert.equal(session.state.result.pages[1].html, pages[1].html)
  assert.equal(session.state.result.audioMatch, null)
})

test("a runtime without the narration call falls back to full renders", async () => {
  const { session, calls } = harness({ renderAudio: async () => null })
  await session.open(book)
  await play(session, 1)
  await play(session, 2)
  assert.equal(calls.paginate.at(-1).audioText, "Segment 2.")
  assert.equal(session.state.result.audioMatch.pageIndex, 1)
})
