// Audit M-08: persisting a converting job must write each finished chapter once.
// Before, every persist re-put the whole job with all earlier chapter blobs, so the
// bytes written over a book grew quadratically with its chapter count.
import test from "node:test"
import assert from "node:assert/strict"
import { IndexedDBJobStore } from "../app/javascript/runtime/job_store.js"
import { JobRepository } from "../app/javascript/runtime/job_repository.js"

import { countingIndexedDB } from "./counting_indexed_db.mjs"
const CHAPTERS = 20
const CHAPTER_BYTES = 50_000


const blobOf = (chapter) => new Blob([ new Uint8Array(CHAPTER_BYTES).fill(chapter % 251) ], { type: "audio/mpeg" })

function liveJob() {
  return {
    snapshot: { jobId: "book", state: "running", outputs: [], chapterProgress: [] },
    document: { jobId: "book", chapters: Array.from({ length: CHAPTERS }, (_, index) => ({ index, name: `C${index}`, text: "Texto" })) },
    preferences: { primary: { engine: "piper", model_id: "pt_BR-faber-medium", voice: null }, secondary: null },
    language: "pt-BR",
    audio: new Map(),
    chunks: new Map(),
    done: Promise.resolve(),
  }
}

test("persisting each finished chapter writes bytes linear in the chapter count", async () => {
  const database = countingIndexedDB()
  const repository = new JobRepository(new IndexedDBJobStore(database.factory), async () => true)
  const job = liveJob()
  for (let chapter = 0; chapter < CHAPTERS; chapter++) {
    job.audio.set(chapter, { chapterIndex: chapter, name: `chapter-${chapter + 1}.mp3`, blob: blobOf(chapter) })
    // The executor persists the sealed audio, then again once the chapter is advertised.
    await repository.persist(job)
    await repository.persist(job)
  }
  const audioBytes = CHAPTERS * CHAPTER_BYTES
  // Linear: every chapter once plus small job records. Quadratic is about CHAPTERS / 2 times larger.
  assert.ok(database.bytes() < audioBytes * 1.5, `wrote ${database.bytes()} bytes for ${audioBytes} bytes of audio`)

  // What was written reads back whole and in chapter order.
  const [ restored ] = await new IndexedDBJobStore(database.factory).list()
  assert.deepEqual(restored.audio.map((audio) => audio.chapterIndex), Array.from({ length: CHAPTERS }, (_, index) => index))
  assert.equal(restored.audio[7].blob.size, CHAPTER_BYTES)
})

test("a chapter retired from the job is deleted from storage and removal clears every chapter", async () => {
  const database = countingIndexedDB()
  const store = new IndexedDBJobStore(database.factory)
  const repository = new JobRepository(store, async () => true)
  const job = liveJob()
  for (let chapter = 0; chapter < 3; chapter++) job.audio.set(chapter, { chapterIndex: chapter, name: `chapter-${chapter + 1}.mp3`, blob: blobOf(chapter) })
  await repository.persist(job)
  job.audio.delete(1)
  await repository.persist(job)
  assert.deepEqual((await store.list())[0].audio.map((audio) => audio.chapterIndex), [ 0, 2 ])
  await store.remove("book")
  assert.deepEqual(await store.list(), [])
  assert.deepEqual([ ...database.stores.values() ].map((rows) => rows.size), [ 0, 0, 0 ])
})

test("a job stored with inline audio by the previous layout still restores and is rewritten per chapter", async () => {
  const legacy = {
    jobId: "old", snapshot: { jobId: "old", state: "finished", outputs: [] },
    document: { jobId: "old", chapters: [ { index: 0, name: "C", text: "Texto" }, { index: 1, name: "D", text: "Texto" } ] },
    preferences: { primary: { engine: "piper", model_id: "pt_BR-faber-medium", voice: null }, secondary: null },
    language: "pt-BR",
    audio: [ { chapterIndex: 0, name: "chapter-1.mp3", blob: blobOf(0) }, { chapterIndex: 1, name: "chapter-2.mp3", blob: blobOf(1) } ],
  }
  const database = countingIndexedDB({ oldVersion: 1, stores: { jobs: [ legacy ] }, keys: { jobs: (row) => row.jobId }, keyPaths: { jobs: "jobId" } })
  const store = new IndexedDBJobStore(database.factory)
  const repository = new JobRepository(store, async () => true)
  await repository.ensureRestored()
  const job = repository.get("old")
  assert.deepEqual([ ...job.audio.keys() ], [ 0, 1 ])
  assert.equal(job.audio.get(1).blob.size, CHAPTER_BYTES)

  await repository.persist(job)
  const inline = [ ...database.stores.get("jobs").values() ].filter((record) => record.audio?.some((audio) => audio.blob))
  assert.deepEqual(inline, [], "the job record no longer carries chapter blobs")
  assert.deepEqual((await new IndexedDBJobStore(database.factory).list())[0].audio.map((audio) => audio.chapterIndex), [ 0, 1 ])
})
