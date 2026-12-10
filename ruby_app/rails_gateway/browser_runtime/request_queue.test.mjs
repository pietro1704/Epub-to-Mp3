import test from "node:test"
import assert from "node:assert/strict"
import { createRequestQueue } from "./workers/request_queue.js"

test("requests run one at a time and a cancelled queued request is skipped", async () => {
  const ran = []
  let release
  const gate = new Promise((resolve) => { release = resolve })
  let running = 0
  let overlap = 0
  const queue = createRequestQueue(async (request) => {
    running += 1
    overlap = Math.max(overlap, running)
    ran.push(request.requestId)
    if (request.requestId === 1) await gate
    running -= 1
  })
  queue.push({ requestId: 1 })
  queue.push({ requestId: 2 })
  const last = queue.push({ requestId: 3 })
  queue.cancel(2)
  release()
  await last
  assert.deepEqual(ran, [ 1, 3 ])
  assert.equal(overlap, 1)
})

test("cancelling the running request lets it finish but reports it as cancelled", async () => {
  const seen = []
  const queue = createRequestQueue(async (request, isCancelled) => { await Promise.resolve(); seen.push(isCancelled()) })
  const done = queue.push({ requestId: 9 })
  await Promise.resolve()
  queue.cancel(9)
  await done
  assert.deepEqual(seen, [ true ])
})

test("cancelling an id that already finished leaves no residue", async () => {
  const seen = []
  const queue = createRequestQueue(async (request, isCancelled) => { seen.push([ request.requestId, isCancelled() ]) })
  await queue.push({ requestId: 1 })
  queue.cancel(1)
  await queue.push({ requestId: 1 })
  assert.deepEqual(seen, [ [ 1, false ], [ 1, false ] ])
})
