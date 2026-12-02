import assert from "node:assert/strict"
import test from "node:test"
import { setImmediate as settled } from "node:timers/promises"
import { StreamPlayer } from "../app/javascript/runtime/stream_player.js"
import { LatencyObservationStore } from "../app/javascript/runtime/latency_observation.js"

// WEB-PLAYER-SKIP-FORWARD (iPhone skip forward, default 15 s): skipping ahead replays audio that
// already exists and never moves the conversion. (Rewinding while the book is still being synthesised replays audio that already
// exists. It must never ask the conversion to move, which would discard and redo synthesis.)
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

test("a skip forward inside the playing segment only moves the clock", async () => {
  const { player, audio, steered } = await playing({ currentTime: 2 })
  await player.forward(5)
  assert.equal(audio.src, "blob:1-1")
  assert.equal(audio.currentTime, 7)
  assert.deepEqual(steered, [])
})

test("a skip forward past the segment end continues in the next segment", async () => {
  const { player, audio, steered } = await playing({ currentTime: 8 })
  await player.forward(5)
  await settled()
  assert.equal(audio.src, "blob:1-2")
  assert.equal(audio.currentTime, 3)
  assert.deepEqual(steered, [], "a skip must not move the running conversion")
})

test("a skip forward past the last available audio stops at its end", async () => {
  const { player, audio } = await playing({ currentTime: 8, segment: 2 })
  await player.forward(60)
  await settled()
  assert.equal(audio.src, "blob:1-2")
  assert.equal(audio.currentTime, 10)
})
