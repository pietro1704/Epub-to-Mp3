import assert from "node:assert/strict"
import test from "node:test"
import { keepScreenOnEnabled, saveKeepScreenOn, ScreenWakeHold } from "../app/javascript/runtime/keep_screen_on.js"

// Mirrors converter_core::keep_screen_on::should_hold, tested in Rust.
const rule = ({ enabled, readerOpen, foreground }) => ({ hold: enabled && readerOpen && foreground })

function fakeWakeLock() {
  const log = []
  return {
    log,
    request: async type => {
      log.push(`request:${type}`)
      return { release: async () => { log.push("release") }, addEventListener() {} }
    },
  }
}

test("the setting is off until the user chooses and then follows their choice", () => {
  const map = new Map()
  const storage = { getItem: key => map.get(key) ?? null, setItem: (key, value) => map.set(key, value) }
  assert.equal(keepScreenOnEnabled(storage, { defaultEnabled: false }), false)
  saveKeepScreenOn(storage, true)
  assert.equal(keepScreenOnEnabled(storage, { defaultEnabled: false }), true)
  saveKeepScreenOn(storage, false)
  assert.equal(keepScreenOnEnabled(storage, { defaultEnabled: true }), false)
})

test("the wake lock is held only with the setting on, an open player and a visible page", async () => {
  const wakeLock = fakeWakeLock()
  let visible = true
  const hold = new ScreenWakeHold({ wakeLock, rule, isVisible: () => visible })
  await hold.update({ enabled: false, open: true })
  assert.deepEqual(wakeLock.log, [])
  await hold.update({ enabled: true })
  assert.deepEqual(wakeLock.log, ["request:screen"])
  await hold.update({ open: true })
  assert.deepEqual(wakeLock.log, ["request:screen"], "no second request while held")
  visible = false
  await hold.update({})
  assert.deepEqual(wakeLock.log, ["request:screen", "release"])
  visible = true
  await hold.update({})
  await hold.update({ open: false })
  assert.deepEqual(wakeLock.log, ["request:screen", "release", "request:screen", "release"])
})

test("a browser without the API or a denied request leaves the page working", async () => {
  const none = new ScreenWakeHold({ wakeLock: undefined, rule, isVisible: () => true })
  await none.update({ enabled: true, open: true })
  const denied = new ScreenWakeHold({ wakeLock: { request: async () => { throw new Error("denied") } }, rule, isVisible: () => true })
  await denied.update({ enabled: true, open: true })
  const noRule = new ScreenWakeHold({ wakeLock: fakeWakeLock(), isVisible: () => true })
  await noRule.update({ enabled: true, open: true })
  assert.equal(noRule.sentinel, null)
})
