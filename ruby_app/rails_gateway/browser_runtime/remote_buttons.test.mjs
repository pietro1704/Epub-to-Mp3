import assert from "node:assert/strict"
import test from "node:test"
import { REMOTE_MODES, remoteButtonsMode, remoteHandlers, saveRemoteButtonsMode } from "../app/javascript/runtime/remote_buttons.js"

// iPhone settings.remoteButtons: headset/car next-previous either change chapter (default) or skip seconds.
const memory = (seed = {}) => ({ getItem: k => seed[k] ?? null, setItem: (k, v) => { seed[k] = String(v) } })
const fakePlayer = () => {
  const calls = []
  return { calls, neighbor: d => (d > 0 ? 3 : 1), jump: i => calls.push([ "jump", i ]), rewind: s => calls.push([ "rewind", s ]), forward: s => calls.push([ "forward", s ]) }
}

test("modes are chapter and skip, chapter by default", () => {
  assert.deepEqual(REMOTE_MODES, [ "chapter", "skip" ])
  assert.equal(remoteButtonsMode(memory()), "chapter")
})

test("the choice persists and unknown values fall back", () => {
  const storage = memory()
  saveRemoteButtonsMode(storage, "skip")
  assert.equal(remoteButtonsMode(storage), "skip")
  saveRemoteButtonsMode(storage, "nonsense")
  assert.equal(remoteButtonsMode(storage), "skip")
  assert.equal(remoteButtonsMode(memory({ "epub-to-mp3:remote-buttons": "x" })), "chapter")
})

test("chapter mode maps next/previous track to the neighbouring chapters", () => {
  const player = fakePlayer()
  const handlers = remoteHandlers("chapter", player, { forward: 30, backward: 15 })
  assert.deepEqual(Object.keys(handlers).sort(), [ "nexttrack", "previoustrack", "seekbackward", "seekforward" ])
  handlers.nexttrack(); handlers.previoustrack()
  assert.deepEqual(player.calls, [ [ "jump", 3 ], [ "jump", 1 ] ])
})

test("skip mode maps next/previous track to the skip intervals", () => {
  const player = fakePlayer()
  const handlers = remoteHandlers("skip", player, { forward: 30, backward: 15 })
  handlers.nexttrack(); handlers.previoustrack()
  assert.deepEqual(player.calls, [ [ "forward", 30 ], [ "rewind", 15 ] ])
})

test("seek actions always skip by the requested offset, else the interval", () => {
  const player = fakePlayer()
  for (const mode of REMOTE_MODES) {
    const handlers = remoteHandlers(mode, player, { forward: 30, backward: 15 })
    handlers.seekbackward({ seekOffset: 7 }); handlers.seekforward()
  }
  assert.deepEqual(player.calls, [ [ "rewind", 7 ], [ "forward", 30 ], [ "rewind", 7 ], [ "forward", 30 ] ])
})

test("chapter mode ignores a missing neighbour", () => {
  const player = { ...fakePlayer(), neighbor: () => null }
  remoteHandlers("chapter", player, { forward: 15, backward: 15 }).nexttrack()
  assert.deepEqual(player.calls, [])
})
