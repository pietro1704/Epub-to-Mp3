import assert from "node:assert/strict"
import test from "node:test"
import { SKIP_INTERVALS, saveSkipInterval, skipInterval } from "../app/javascript/runtime/skip_interval.js"

// WEB-SKIP-INTERVALS (iPhone Settings > Playback): skip forward and backward are each 15, 30, 45 or 60
// seconds, default 15, and an unsupported stored value falls back to 15.
const memory = (seed = {}) => ({ getItem: key => seed[key] ?? null, setItem: (key, value) => { seed[key] = value } })

test("the choices are the iPhone ones", () => assert.deepEqual(SKIP_INTERVALS, [ 15, 30, 45, 60 ]))

test("each direction defaults to 15 seconds", () => {
  assert.equal(skipInterval(memory(), "forward"), 15)
  assert.equal(skipInterval(memory(), "backward"), 15)
})

test("a saved interval is kept per direction", () => {
  const storage = memory()
  saveSkipInterval(storage, "forward", 45)
  saveSkipInterval(storage, "backward", 30)
  assert.equal(skipInterval(storage, "forward"), 45)
  assert.equal(skipInterval(storage, "backward"), 30)
})

test("an unsupported stored or saved value is ignored", () => {
  const storage = memory({ "epub-to-mp3:skip-forward": "20" })
  assert.equal(skipInterval(storage, "forward"), 15)
  saveSkipInterval(storage, "forward", 20)
  assert.equal(skipInterval(storage, "forward"), 15)
})

test("missing storage still gives the default", () => assert.equal(skipInterval(null, "forward"), 15))
