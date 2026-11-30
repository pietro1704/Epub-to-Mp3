import assert from "node:assert/strict"
import test from "node:test"
import { setImmediate as settled } from "node:timers/promises"
import { StreamPlayer } from "../app/javascript/runtime/stream_player.js"
import { LatencyObservationStore } from "../app/javascript/runtime/latency_observation.js"

// WEB-PDF-PARITY: rewinding while the book is still being synthesised replays audio that already
// exists. It must never ask the conversion to move, which would discard and redo synthesis.
async function playing({ currentTime, segment = 1, chapter = 1, paused = false } = {}) {
  const steered = []
  const published = []
  const chunk = (owner, index) => ({ index, url: `blob:${owner}-${index}`, durationSeconds: 10, text: `Chapter ${owner} part ${index}.` })
  const client = {
    getChapterManifest: async (_job, owner) => ({ chunks: [ 0, 1, 2 ].map(index => chunk(owner, index)) }),
    listenFrom: async (...args) => { steered.push(args) }, playbackFeedback: async () => {},
  }
  let plays = 0
  // As in a browser, currentSrc follows src only after the current task.
  let selected = "", assigned = ""
  const audio = {
    currentTime: 0, duration: 10, paused: false, get currentSrc() { return selected },
    get src() { return assigned },
    set src(value) { assigned = value; setImmediate(() => { selected = assigned; if (assigned) this.onselected?.() }) },
    hasAttribute() { return Boolean(this.src) }, removeAttribute() { this.src = "" }, load() {},
    pause() { this.paused = true }, async play() { this.paused = false; plays++ },
  }
  const player = new StreamPlayer({ client, audio, storage: null, latency: new LatencyObservationStore(),
    render() {}, publish: detail => published.push(detail) })
  player.update("job", { state: "running", chapterProgress: [ 0, 1 ].map(index => ({ index, status: "completed", name: `Page ${index + 1}` })) })
  player.started = true
  await player.select(chapter, segment, false)
  await settled()
  audio.currentTime = currentTime
  audio.paused = paused
  return { player, audio, steered, published, plays: () => plays }
}

test("a rewind inside the playing segment only moves the clock", async () => {
  const { player, audio, steered } = await playing({ currentTime: 18 })
  await player.rewind(15)
  assert.equal(audio.src, "blob:1-1")
  assert.equal(audio.currentTime, 3)
  assert.deepEqual(steered, [])
})

test("a rewind past the segment start continues in earlier audio and chapters", async () => {
  const { player, audio, steered } = await playing({ currentTime: 4 })
  await player.rewind(15)
  await settled()
  assert.equal(audio.src, "blob:0-2")
  assert.equal(audio.currentTime, 9)
  assert.equal(player.chapter, 0)
  assert.deepEqual(steered, [], "a rewind must not move the running conversion")
})

test("two quick rewinds add up", async () => {
  const { player, audio } = await playing({ currentTime: 8, segment: 2 })
  await Promise.all([ player.rewind(15), player.rewind(15) ])
  assert.equal(audio.src, "blob:0-2")
  assert.equal(audio.currentTime, 8)
})

test("a rewind past the first audio stops at its start", async () => {
  const { player, audio, steered } = await playing({ currentTime: 2, segment: 0, chapter: 0 })
  await player.rewind(15)
  assert.equal(audio.src, "blob:0-0")
  assert.equal(audio.currentTime, 0)
  assert.deepEqual(steered, [])
})

test("a paused listener stays paused after rewinding into an earlier segment", async () => {
  const { player, audio, plays } = await playing({ currentTime: 1, paused: true })
  const before = plays()
  await player.rewind(15)
  await settled()
  assert.equal(audio.src, "blob:0-2")
  assert.equal(plays(), before)
})

test("the announced segment and the player's chapter label name the same chapter", async () => {
  const { player, published } = await playing({ currentTime: 4 })
  await player.rewind(15)
  await settled()
  player.playing()
  assert.equal(published.at(-1).chapterIndex, player.chapter)
  assert.equal(published.at(-1).segmentText, "Chapter 0 part 2.")
})

test("a paused rewind into another segment announces it, so the highlight follows the label", async () => {
  const { player, published } = await playing({ currentTime: 4, paused: true })
  await player.rewind(15)
  await settled()
  await settled()
  assert.equal(published.at(-1)?.chapterIndex, player.chapter)
  assert.equal(published.at(-1)?.segmentText, "Chapter 0 part 2.")
})
