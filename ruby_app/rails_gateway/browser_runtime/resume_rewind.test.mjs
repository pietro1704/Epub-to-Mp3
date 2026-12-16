import assert from "node:assert/strict"
import test from "node:test"
import { setImmediate as settled } from "node:timers/promises"
import { StreamPlayer } from "../app/javascript/runtime/stream_player.js"
import { LatencyObservationStore } from "../app/javascript/runtime/latency_observation.js"

// One 60 s segment of chapter 4; the resume rule is the injected Rust call.
function fixture({ rule, clock }) {
  const manifest = { chunks: [ { index: 0, url: "blob:long", durationSeconds: 60, text: "Long." } ] }
  const client = { getChapterManifest: async () => manifest, listenFrom: async () => {}, playbackFeedback: async () => {} }
  const audio = {
    currentTime: 0, duration: 60, paused: false, ended: false, src: "", get currentSrc() { return this.src },
    hasAttribute() { return Boolean(this.src) }, removeAttribute() { this.src = "" }, load() {}, pause() {}, async play() {},
  }
  const storage = { getItem: () => null, setItem() {}, removeItem() {} }
  const player = new StreamPlayer({
    client, audio, storage, latency: new LatencyObservationStore(), render() {}, publish() {}, resumeRule: rule, now: () => clock.now,
  })
  player.update("job", { state: "finished", chapterProgress: [ { index: 4, status: "completed", name: "4" } ] })
  return { player, audio }
}
const rewoundBy = seconds => ({ pause: "short", rewindSeconds: seconds, positionSeconds: 0 })

test("resuming after a pause asks the Rust rule and steps back by its answer", async () => {
  const clock = { now: 1_000 }
  const requests = []
  const { player, audio } = fixture({ clock, rule: request => {
    requests.push(request)
    return { pause: "short", rewindSeconds: 10, positionSeconds: request.positionSeconds - 10 }
  } })
  player.start()
  await settled()
  audio.currentTime = 30
  audio.paused = true
  player.paused()
  clock.now += 6 * 60_000
  audio.paused = false
  player.resumed()
  await settled()
  assert.deepEqual(requests, [ { pausedAtMs: 1_000, nowMs: 1_000 + 360_000, positionSeconds: 30, savedPositionSeconds: 30 } ])
  assert.equal(audio.currentTime, 20)
})

test("the rewind never goes below the start of the chapter", async () => {
  const clock = { now: 0 }
  const { player, audio } = fixture({ clock, rule: request => ({ pause: "long", rewindSeconds: 30, positionSeconds: Math.max(0, request.positionSeconds - 30) }) })
  player.start()
  await settled()
  audio.currentTime = 4
  player.paused()
  clock.now += 2 * 24 * 3_600_000
  player.resumed()
  await settled()
  assert.equal(audio.currentTime, 0)
})

test("a position chosen while paused is reported to the rule and resumes where it is", async () => {
  const clock = { now: 0 }
  const requests = []
  const { player, audio } = fixture({ clock, rule: request => {
    requests.push(request)
    return { pause: "micro", rewindSeconds: 0, positionSeconds: request.positionSeconds }
  } })
  player.start()
  await settled()
  audio.currentTime = 30
  player.paused()
  audio.currentTime = 50
  clock.now += 20_000
  player.resumed()
  await settled()
  assert.equal(requests[0].savedPositionSeconds, 30)
  assert.equal(requests[0].positionSeconds, 50)
  assert.equal(audio.currentTime, 50)
})

test("the pause at the end of a segment, and a play without a pause, do not rewind", async () => {
  const clock = { now: 0 }
  const requests = []
  const { player, audio } = fixture({ clock, rule: request => { requests.push(request); return rewoundBy(10) } })
  player.start()
  await settled()
  audio.currentTime = 30
  audio.ended = true
  player.paused()
  audio.ended = false
  clock.now += 10 * 60_000
  player.resumed()
  player.resumed()
  await settled()
  assert.deepEqual(requests, [])
  assert.equal(audio.currentTime, 30)
})
