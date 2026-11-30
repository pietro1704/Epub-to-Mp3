import test from "node:test"
import assert from "node:assert/strict"
import { setImmediate as settled } from "node:timers/promises"
import { ReaderSession } from "../app/javascript/runtime/reader_session.js"
import { DEFAULT_READER_PREFS } from "../app/javascript/runtime/reader_preferences.js"
import { StreamPlayer } from "../app/javascript/runtime/stream_player.js"
import { LatencyObservationStore } from "../app/javascript/runtime/latency_observation.js"

// WEB-PDF-PARITY: like Apple and Flutter, touching a word plays from the beginning of that word.
const first = "𝔸 synthetic header. The bell rang twice. A lantern moved along the pier and the bell rang twice again before dawn."
const open = async () => {
  const session = new ReaderSession({ inspect: async () => assert.fail("EPUB inspector used for a PDF"),
    inspectPdf: async () => ({ bookTitle: "Synthetic", chapters: [ { index: "1", name: "First", sourcePath: "page-1", text: first } ] }),
    render: async () => assert.fail("EPUB renderer used for a PDF"),
    preferences: { ...DEFAULT_READER_PREFS, followAudio: true }, savePreferences: () => {} })
  await session.open({ id: "pdf", file: new File([ "%PDF" ], "book.pdf") })
  session.setPdfPageText(1, [ "𝔸 synthetic header. The bell rang twice.", "A lantern moved along the pier and the bell" ])
  session.setPdfPageText(2, [ "rang twice again before dawn." ])
  session.setPdfVisiblePages([ 1 ])
  return session
}
// The offset the converter takes counts code points, not UTF-16 units.
const offsetOf = text => Array.from(first.slice(0, first.indexOf(text))).length

test("a touched word starts at its beginning, even when its phrase appeared before", async () => {
  const target = (await open()).pdfWordTarget(1, 1, "A lantern moved along the pier and the be".length)
  assert.equal(target.chapterIndex, "1")
  assert.equal(target.textOffset, offsetOf("bell rang twice again"))
  assert.ok(target.pageText.startsWith("bell rang twice again"), target.pageText)
})

test("text the chapter does not narrate offers nothing", async () => {
  const session = await open()
  session.setPdfPageText(2, [ "Completely unrelated footer words" ])
  assert.equal(session.pdfWordTarget(2, 0, 3), null)
  assert.equal(session.pdfWordTarget(9, 0, 0), null)
})

test("the player asks the converter to start at the touched word, finished or not", async () => {
  for (const state of [ "running", "finished" ]) {
    const steered = []
    const client = { getChapterManifest: async () => ({ chunks: [] }), listenFrom: async (...args) => { steered.push(args) },
      playbackFeedback: async () => {} }
    const audio = { currentTime: 0, src: "", paused: true, hasAttribute: () => false, removeAttribute() {}, load() {}, pause() {}, async play() {} }
    const player = new StreamPlayer({ client, audio, storage: null, latency: new LatencyObservationStore(), interval: 1e9,
      render() {}, publish() {} })
    player.update("job", { state, chapterProgress: [ { index: 0, status: "completed", name: "First" } ] })
    player.listenAt(0, "bell rang twice again before dawn.", 41)
    await settled()
    assert.deepEqual(steered, [ [ "job", 0, 41 ] ], state)
    player.stop()
  }
})
