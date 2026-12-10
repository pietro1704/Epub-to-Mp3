// Review item 21 (2026-12-10): a model install hashes the bytes it received instead of
// reading a second full copy back from a Blob, and job execution hands segment and
// chapter audio to Blob without first copying each buffer.
import test from "node:test"
import assert from "node:assert/strict"
import { installArtifacts, installedModel } from "../app/javascript/runtime/model_installation.js"
import { browserArtifacts } from "../app/javascript/runtime/tts_catalog.js"
import { MemoryJobStore } from "../app/javascript/runtime/job_store.js"
import { JobRepository } from "../app/javascript/runtime/job_repository.js"
import { JobExecution } from "../app/javascript/runtime/job_execution.js"

/** Counts full reads of Blob contents while `run` executes. */
async function blobReads(run) {
  const original = Blob.prototype.arrayBuffer
  let reads = 0
  Blob.prototype.arrayBuffer = function () { reads++; return original.call(this) }
  try { await run() } finally { Blob.prototype.arrayBuffer = original }
  return reads
}

/** Counts Uint8Array copies made with slice() while `run` executes. */
async function byteSlices(run) {
  const original = Uint8Array.prototype.slice
  let slices = 0
  Uint8Array.prototype.slice = function (...args) { slices++; return original.apply(this, args) }
  try { await run() } finally { Uint8Array.prototype.slice = original }
  return slices
}

class Directory {
  files = new Map()
  async getFileHandle(name, options = {}) {
    if (!this.files.has(name)) {
      if (!options.create) throw new DOMException("Not found", "NotFoundError")
      this.files.set(name, new Blob())
    }
    return {
      getFile: async () => this.files.get(name),
      createWritable: async () => {
        let pending
        return {
          // OPFS accepts a Blob or a BufferSource and getFile() returns a File.
          write: async (data) => { pending = data instanceof Blob ? data : new Blob([ data ]) },
          close: async () => { this.files.set(name, pending) },
          abort: async () => {},
        }
      },
    }
  }
  async removeEntry(name) {
    if (!this.files.delete(name)) throw new DOMException("Not found", "NotFoundError")
  }
}

async function fixtureModel() {
  const model = { id: "voice", artifacts: [] }
  const content = new Map()
  for (const [ name, size ] of [ [ "model.onnx", 300_000 ], [ "model.onnx.json", 64 ] ]) {
    const url = "https://models.example/" + name
    const bytes = new Uint8Array(size).map((_, index) => index % 251)
    const sha256 = Buffer.from(await crypto.subtle.digest("SHA-256", bytes)).toString("hex")
    model.artifacts.push({ name, url, bytes: size, sha256 })
    content.set(url, bytes)
  }
  return { model, content }
}

/** Streams the body in small chunks, as a network response does. */
function chunked(bytes, size = 16_384) {
  return new Response(new ReadableStream({
    start(controller) {
      for (let offset = 0; offset < bytes.length; offset += size) controller.enqueue(bytes.slice(offset, offset + size))
      controller.close()
    },
  }))
}

test("installing a model reads each artifact back once, only for the final verification", async () => {
  const { model, content } = await fixtureModel()
  const directory = new Directory()
  const reads = await blobReads(() => installArtifacts(model, directory, async (url) => chunked(content.get(url))))
  assert.equal(reads, model.artifacts.length, `read ${reads} Blob copies installing ${model.artifacts.length} artifacts`)
  assert.equal(await installedModel(model, directory), true)
  for (const artifact of browserArtifacts(model)) {
    assert.deepEqual(new Uint8Array(await directory.files.get(artifact.name).arrayBuffer()), content.get(artifact.url))
  }
})

test("a body longer or shorter than the catalog size fails the checksum and installs nothing", async () => {
  const { model, content } = await fixtureModel()
  for (const extra of [ 1, -1 ]) {
    const directory = new Directory()
    const download = async (url) => {
      const bytes = content.get(url)
      return chunked(extra > 0 ? new Uint8Array([ ...bytes, 7 ]) : bytes.subarray(0, bytes.length - 1))
    }
    await assert.rejects(installArtifacts(model, directory, download), /checksum validation failed/)
    assert.deepEqual([ ...directory.files.keys() ], [])
  }
})

test("job execution stores segment and chapter audio without slicing a copy first", async () => {
  URL.createObjectURL = () => "blob:fixture"
  URL.revokeObjectURL = () => {}
  const faber = { engine: "piper", model_id: "pt_BR-faber-medium", voice: null }
  const segments = 3
  let cursor = 0
  const session = {
    next_segment: () => cursor < segments
      ? JSON.stringify({ chapter: 0, index: cursor, total: segments, text: `parte ${cursor}`, selection: faber, fallback_used: false })
      : "null",
    provider_failed() {},
    accept_audio: () => { cursor++; return cursor === segments },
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
  const slices = await byteSlices(async () => { execution.enqueue(job); await job.done })
  assert.equal(job.snapshot.state, "finished")
  assert.equal(slices, 0, `sliced ${slices} audio buffers before handing them to Blob`)
  assert.deepEqual([ ...new Uint8Array(await job.audio.get(0).blob.arrayBuffer()) ], [ 10, 11, 20, 21, 30, 31 ])
})
