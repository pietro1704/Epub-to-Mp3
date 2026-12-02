import assert from "node:assert/strict"
import test from "node:test"
import { StreamPlayer } from "../app/javascript/runtime/stream_player.js"
import { LatencyObservationStore } from "../app/javascript/runtime/latency_observation.js"

// WEB-PLAYER-RATES-APPLY: every speed the iPhone menu offers must take effect and be remembered.
const IPHONE_RATES = [ 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3 ]

function player(stored = {}) {
  const audio = { playbackRate: 1, hasAttribute: () => false, pause() {}, removeAttribute() {}, load() {} }
  const storage = { getItem: key => stored[key] ?? null, setItem: (key, value) => { stored[key] = value } }
  return { audio, stored, player: new StreamPlayer({ client: {}, audio, storage, latency: new LatencyObservationStore(), render() {}, publish() {} }) }
}

for (const rate of IPHONE_RATES) {
  test(`choosing ${rate}x changes the playback speed and is remembered`, () => {
    const { player: p, audio, stored } = player()
    p.setRate(rate)
    assert.equal(audio.playbackRate, rate)
    assert.equal(p.rate, rate)
    assert.equal(player(stored).player.rate, rate)
  })
}
