import test from "node:test"
import assert from "node:assert/strict"
import { ConversionClient } from "../app/javascript/runtime/conversion_client.js"
import { ConversionWorkspace } from "../app/javascript/runtime/conversion_workspace.js"

// A job whose snapshot the execution mutates in place, as JobExecution does.
const snapshot = { jobId: "j1", state: "running", progressPercent: 0, completedSegments: 0, events: [],
  chapterProgress: Array.from({ length: 100 }, (_, index) => ({ index, name: `c${index}`, status: "pending" })) }
const job = { snapshot, document: {}, preferences: {} }
const repository = { ensureRestored: async () => {}, get: () => job }
const client = new ConversionClient({ runtime: {}, repository, execution: {}, loadPreferences: () => ({}) })

const tick = () => new Promise((resolve) => setTimeout(resolve, 5))
async function countWhileIdle(run) {
  const original = globalThis.structuredClone
  let clones = 0
  globalThis.structuredClone = (...args) => { clones++; return original(...args) }
  try { await run() } finally { globalThis.structuredClone = original }
  return clones
}

test("idle polling neither clones the snapshot nor notifies the page", async () => {
  const workspace = new ConversionWorkspace({ client, pollIntervalMs: 1 })
  workspace.update({ activeJobId: "j1" })
  let notifications = 0
  workspace.subscribe(() => notifications++)
  const baseline = notifications
  const abort = new AbortController()
  const clones = await countWhileIdle(async () => {
    const following = workspace.follow("j1", false).catch(() => {})
    await tick(); const settled = notifications
    for (let i = 0; i < 20; i++) await tick()
    assert.equal(notifications, settled, "an unchanged tick must not notify listeners")
    snapshot.state = "finished"
    await following
  })
  abort.abort()
  assert.ok(baseline >= 1)
  assert.ok(clones <= 3, `expected only changed ticks to clone, saw ${clones}`)
})

test("a change reaches the page on the next tick", async () => {
  snapshot.state = "running"
  const workspace = new ConversionWorkspace({ client, pollIntervalMs: 1 })
  workspace.update({ activeJobId: "j1" })
  const seen = []
  workspace.subscribe((state) => seen.push(state.snapshot?.chapterProgress?.[3]?.status))
  const following = workspace.follow("j1", false)
  await tick()
  snapshot.chapterProgress[3].status = "completed"
  await tick(); await tick()
  snapshot.state = "finished"
  await following
  assert.ok(seen.includes("completed"))
})
