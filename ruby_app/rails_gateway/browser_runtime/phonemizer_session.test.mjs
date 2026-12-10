import test from "node:test"
import assert from "node:assert/strict"
import { createPhonemizerSession } from "./workers/phonemizer_session.js"

/** A fake phonemizer module factory that counts constructions. */
function fakeFactory({ failOnSecondCall = false } = {}) {
  const made = []
  const create = async (sink) => {
    const module = { calls: [], sink }
    module.callMain = (args) => {
      module.calls.push(args)
      if (failOnSecondCall && module.calls.length > 1) throw new Error("module aborted")
      module.sink.ids = [ 1, 2 ]
      module.sink.phonemes = [ "a" ]
    }
    made.push(module)
    return module
  }
  return { made, create }
}

test("one phonemizer module serves every segment of a voice", async () => {
  const factory = fakeFactory()
  const session = createPhonemizerSession(factory.create)
  for (let i = 0; i < 5; i += 1) {
    const result = await session.phonemize([ "-l", "pt-br", String(i) ])
    assert.deepEqual(result.ids, [ 1, 2 ])
  }
  assert.equal(factory.made.length, 1)
  assert.equal(factory.made[0].calls.length, 5)
})

test("a module that fails is discarded and the segment retried once on a fresh module", async () => {
  const factory = fakeFactory({ failOnSecondCall: true })
  const session = createPhonemizerSession(factory.create)
  await session.phonemize([ "a" ])
  const result = await session.phonemize([ "b" ])
  assert.deepEqual(result.ids, [ 1, 2 ])
  assert.equal(factory.made.length, 2)
})

test("each segment starts from a clean result", async () => {
  const state = { n: 0 }
  const session = createPhonemizerSession(async (sink) => ({ callMain: () => { if (state.n++ === 0) { sink.ids = [ 7 ] } } }))
  assert.deepEqual((await session.phonemize([])).ids, [ 7 ])
  assert.equal((await session.phonemize([])).ids, undefined)
})
