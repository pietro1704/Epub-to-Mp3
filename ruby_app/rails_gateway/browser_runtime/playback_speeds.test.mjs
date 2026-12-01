import test from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"

// The iPhone 16e app is the reference (PlaybackRate.primaryRates). Web code must not read the
// ios/ tree, so the list is pinned here; the Flutter test reads the Swift source itself.
const REFERENCE_RATES = [ 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3 ]

test("the web player speed menu offers exactly the 16e rates", () => {
  const view = readFileSync(new URL("../app/views/progress/_player.html.erb", import.meta.url), "utf8")
  const rates = JSON.parse(view.match(/<% (\[[0-9., ]+\])\.each do \|rate\| %>/)[1])
  assert.deepEqual(rates, REFERENCE_RATES)
})
