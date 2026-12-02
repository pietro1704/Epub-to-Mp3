import assert from "node:assert/strict"
import test from "node:test"
import { SleepTimer } from "../app/javascript/runtime/sleep_timer.js"

// WEB-PLAYER-SLEEP-TIMER: mirrors iPhone SleepPlaybackTimer. A positive duration pauses playback when
// it expires after a fade (20 half-second steps), zero cancels, and volume is always restored.
function setup() {
  let clock = 0
  const audio = { volume: 1, paused: false, pause() { this.paused = true }, volumes: [] }
  const sleeps = []
  const timer = new SleepTimer({ audio, now: () => clock, sleep: async ms => { sleeps.push(ms); audio.volumes.push(audio.volume) } })
  return { timer, audio, sleeps, advance: seconds => { clock += seconds * 1000 } }
}

test("playback keeps going until the timer expires", async () => {
  const { timer, audio, advance } = setup()
  timer.set(5)
  advance(299)
  await timer.tick()
  assert.equal(audio.paused, false)
  assert.equal(timer.remainingSeconds, 1)
})

test("at expiry the volume fades out, playback pauses and the volume returns", async () => {
  const { timer, audio, sleeps, advance } = setup()
  timer.set(5)
  advance(300)
  await timer.tick()
  assert.equal(audio.paused, true)
  assert.equal(sleeps.length, 21, "twenty intervals plus the zero-volume step, as on iPhone")
  assert.ok(audio.volumes.every((v, i) => i === 0 || v < audio.volumes[i - 1]), "volume must fall step by step")
  assert.equal(audio.volumes.at(-1), 0)
  assert.equal(audio.volume, 1)
  assert.equal(timer.remainingSeconds, 0)
})

test("cancelling before expiry never pauses", async () => {
  const { timer, audio, advance } = setup()
  timer.set(15)
  timer.cancel()
  advance(900)
  await timer.tick()
  assert.equal(audio.paused, false)
  assert.equal(timer.remainingSeconds, 0)
})

test("cancelling during the fade keeps playing at the original volume", async () => {
  const { timer, audio, advance } = setup()
  timer.sleep = async () => { timer.cancel() }
  timer.set(5)
  advance(300)
  await timer.tick()
  assert.equal(audio.paused, false)
  assert.equal(audio.volume, 1)
})
