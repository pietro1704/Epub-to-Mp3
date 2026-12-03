// Audit M-08: once a chapter's blob exists, the per-segment object URLs are released.
import test from "node:test"
import assert from "node:assert/strict"
import { MemoryJobStore } from "../app/javascript/runtime/job_store.js"
import { JobRepository } from "../app/javascript/runtime/job_repository.js"
import { JobExecution } from "../app/javascript/runtime/job_execution.js"

const made = new Map()
const revoked = new Set()
URL.createObjectURL = (blob) => { const url = `blob:fx-${made.size + 1}`; made.set(url, blob); return url }
URL.revokeObjectURL = (url) => { revoked.add(url) }

const faber = { engine: "piper", model_id: "pt_BR-faber-medium", voice: null }
const SEGMENTS = 3

test("segment object URLs are revoked when the chapter blob is used, and chunks stay playable", async () => {
  let cursor = 0
  const session = {
    next_segment: () => cursor < SEGMENTS
      ? JSON.stringify({ chapter: 0, index: cursor, total: SEGMENTS, text: `parte ${cursor}`, selection: faber, fallback_used: false })
      : "null",
    provider_failed() {},
    accept_audio: () => { cursor++; return cursor === SEGMENTS },
    chapter_audio: () => new Uint8Array([ 10, 11, 20, 21, 30, 31 ]),
    cancel() {},
    free() {},
  }
  let produced = 0
  const runtime = {
    validateSelection: async () => {},
    capturePreferences: async (preferences) => structuredClone(preferences),
    create: async () => session,
    synthesize: async () => { produced++; return new Uint8Array([ produced * 10, produced * 10 + 1 ]) },
  }
  const repository = new JobRepository(new MemoryJobStore(), async () => true)
  const execution = new JobExecution({ runtime, repository, seal: async () => undefined })
  const job = {
    snapshot: { jobId: "j", state: "queued", outputs: [], chapterProgress: [ { index: 0, status: "pending" } ] },
    document: { jobId: "j", chapters: [ { index: 0, name: "C", text: "Texto" } ] },
    preferences: { primary: { ...faber }, secondary: null, allow_online_fallback: false },
    language: "pt-BR",
    audio: new Map(), chunks: new Map(), done: Promise.resolve(),
  }
  await repository.commitNew(job)
  execution.enqueue(job)
  await job.done
  assert.equal(job.snapshot.state, "finished")

  const segmentUrls = [ ...made.keys() ].slice(0, SEGMENTS)
  assert.deepEqual(segmentUrls.map((url) => revoked.has(url)), [ true, true, true ], "segment URLs outlive their chapter")
  const manifest = job.chunks.get(0)
  assert.equal(manifest.chunks.length, SEGMENTS)
  for (const [ index, chunk ] of manifest.chunks.entries()) {
    assert.ok(!revoked.has(chunk.url), "the player's URL must stay live")
    assert.deepEqual([ ...new Uint8Array(await made.get(chunk.url).arrayBuffer()) ], [ (index + 1) * 10, (index + 1) * 10 + 1 ])
  }
})
