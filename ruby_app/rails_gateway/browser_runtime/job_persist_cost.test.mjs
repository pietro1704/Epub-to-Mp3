// Review items 3 and 4 (2026-12-10): persisting a job must not clone or rewrite the book text
// each time, and sealing or restoring chapter audio must not serialize the whole document per
// chapter or hash every stored blob.
import test from "node:test"
import assert from "node:assert/strict"
import { IndexedDBJobStore, MemoryJobStore } from "../app/javascript/runtime/job_store.js"
import { JobRepository } from "../app/javascript/runtime/job_repository.js"
import * as identity from "../app/javascript/runtime/audio_identity.js"
const { audioSeals, storedAudioUse } = identity
import { countingIndexedDB } from "./counting_indexed_db.mjs"

const CHAPTERS = 10
const CHAPTER_TEXT = 100_000
const BOOK_TEXT = CHAPTERS * CHAPTER_TEXT
const faber = { engine: "piper", model_id: "pt_BR-faber-medium", voice: null }
const preferences = { primary: { ...faber }, secondary: null, allow_online_fallback: false }

const bookOf = (jobId, letter = "a") => ({
  jobId,
  bookTitle: "Synthetic",
  chapters: Array.from({ length: CHAPTERS }, (_, index) => ({ index, name: `C${index}`, text: letter.repeat(CHAPTER_TEXT), charCount: CHAPTER_TEXT })),
})

function liveJob(jobId = "book", document = bookOf(jobId)) {
  return {
    snapshot: { jobId, state: "running", outputs: [], chapterProgress: [] },
    document, preferences, language: "pt-BR", audio: new Map(), chunks: new Map(), done: Promise.resolve(),
  }
}

/** Characters handed to structuredClone while `run` executes. */
async function clonedCharacters(run) {
  const original = globalThis.structuredClone
  let total = 0
  globalThis.structuredClone = (value, options) => { total += JSON.stringify(value)?.length ?? 0; return original(value, options) }
  try { await run() } finally { globalThis.structuredClone = original }
  return total
}

test("persisting a job clones and writes the book text once, however many persists", async () => {
  const database = countingIndexedDB()
  const repository = new JobRepository(new IndexedDBJobStore(database.factory), async () => true)
  const job = liveJob()
  const cloned = await clonedCharacters(async () => {
    for (let chapter = 0; chapter < CHAPTERS; chapter++) {
      job.audio.set(chapter, { chapterIndex: chapter, name: `chapter-${chapter + 1}.mp3`, blob: new Blob([ new Uint8Array(10) ]) })
      await repository.persist(job)
      await repository.persist(job)
    }
  })
  assert.ok(cloned < BOOK_TEXT * 0.5, `cloned ${cloned} characters over 20 persists of a ${BOOK_TEXT} character book`)
  const textBytes = database.written.filter((put) => put.store !== "chapters").reduce((sum, put) => sum + put.bytes, 0)
  assert.ok(textBytes < BOOK_TEXT * 1.5, `wrote ${textBytes} bytes of job and text records for a ${BOOK_TEXT} character book`)

  const [ restored ] = await new IndexedDBJobStore(database.factory).list()
  assert.deepEqual(restored.document, job.document)
  assert.deepEqual(restored.audio.map((audio) => audio.chapterIndex), Array.from({ length: CHAPTERS }, (_, index) => index))
})

test("jobs with the same book text share one stored text, which goes with its last job", async () => {
  const database = countingIndexedDB()
  const store = new IndexedDBJobStore(database.factory)
  const repository = new JobRepository(store, async () => true)
  const same = bookOf("shared")
  await repository.persist(liveJob("first", same))
  await repository.persist(liveJob("second", structuredClone(same)))
  const textRows = () => database.stores.get("documents")?.size ?? 0
  assert.equal(textRows(), 1)
  await store.remove("first")
  assert.equal((await store.list())[0].document.chapters.length, CHAPTERS)
  await store.remove("second")
  assert.equal(textRows(), 0)
})

test("a record that still carries its text inline restores and moves the text over on its next save", async () => {
  const legacy = {
    jobId: "old", snapshot: { jobId: "old", state: "finished", outputs: [] }, document: bookOf("old"),
    preferences, language: "pt-BR", audio: [],
  }
  const database = countingIndexedDB({ oldVersion: 2, stores: { jobs: [ legacy ] }, keys: { jobs: (row) => row.jobId }, keyPaths: { jobs: "jobId" } })
  const store = new IndexedDBJobStore(database.factory)
  const repository = new JobRepository(store, async () => true)
  await repository.ensureRestored()
  await repository.persist(repository.get("old"))
  assert.equal([ ...database.stores.get("jobs").values() ][0].document, undefined)
  assert.deepEqual((await new IndexedDBJobStore(database.factory).list())[0].document, legacy.document)
})

// Stands in for tts_request_cache_material_v2: any argument change changes the material.
const calls = []
const cacheMaterial = (...args) => { calls.push(args); return JSON.stringify(args) }

const receiptFor = (chapter) => ({
  version: 2, session_id: "current", source_index: chapter, segment_index: 0, format: { encoding: "mp3" },
  identity: {
    selection: { version: 2, provider: "piper", runtime: "piper-web", model_id: faber.model_id, model_revision: "sha", voice: null, options: {} },
    runtime_revision: "runtime-1", artifacts: { model: "sha" }, reusable: true,
  },
})

function trackedBlob(bytes) {
  const blob = new Blob([ new Uint8Array(bytes) ])
  const tracked = { reads: 0, blob }
  const original = blob.arrayBuffer.bind(blob)
  blob.arrayBuffer = () => { tracked.reads++; return original() }
  return tracked
}

/** Bytes handed to SHA-256 while `run` executes. */
async function digestedBytes(run) {
  const subtle = globalThis.crypto.subtle
  const original = subtle.digest.bind(subtle)
  let total = 0
  subtle.digest = (algorithm, data) => { total += data.byteLength; return original(algorithm, data) }
  try { await run() } finally { subtle.digest = original }
  return total
}

test("sealing each chapter digests and serializes the book text once, not once per chapter", async () => {
  calls.length = 0
  const source = { document: bookOf("seal"), preferences, language: "pt-BR" }
  const digested = await digestedBytes(async () => {
    for (let chapter = 0; chapter < CHAPTERS; chapter++) {
      const audio = { chapterIndex: chapter, name: `chapter-${chapter + 1}.mp3`, blob: new Blob([ new Uint8Array(3) ]), ttsReceipts: [ receiptFor(chapter) ] }
      assert.ok(await audioSeals(source, audio, cacheMaterial))
    }
  })
  assert.equal(calls.length, CHAPTERS)
  for (const [ serialized ] of calls) assert.ok(serialized.length < 2_000, `the seal serialized ${serialized.length} characters of source`)
  assert.ok(digested < BOOK_TEXT * 3, `hashed ${digested} bytes sealing ${CHAPTERS} chapters of a ${BOOK_TEXT} character book`)
})

test("restore trusts the stored identity: no stored blob is read or hashed", async () => {
  const source = { document: bookOf("restore"), preferences, language: "pt-BR" }
  const store = new MemoryJobStore()
  const tracked = []
  const audio = []
  for (let chapter = 0; chapter < 3; chapter++) {
    const blob = trackedBlob(5)
    tracked.push(blob)
    const artifact = { chapterIndex: chapter, name: `chapter-${chapter + 1}.mp3`, blob: blob.blob, ttsReceipts: [ receiptFor(chapter) ] }
    audio.push({ ...artifact, ...(await audioSeals(source, artifact, cacheMaterial)) })
  }
  await store.save({ ...source, jobId: "restore", snapshot: { jobId: "restore", state: "finished", outputs: [] }, audio })
  for (const blob of tracked) blob.reads = 0
  const repository = new JobRepository(store, (saved, artifact) => storedAudioUse(saved, artifact, cacheMaterial))
  await repository.ensureRestored()
  assert.equal(repository.get("restore").audio.size, 3)
  assert.deepEqual(tracked.map((blob) => blob.reads), [ 0, 0, 0 ])
})

test("a stored blob is hashed only when its recorded size no longer matches", async () => {
  const source = { document: bookOf("size"), preferences, language: "pt-BR" }
  const original = trackedBlob(5)
  const artifact = { chapterIndex: 0, name: "chapter-1.mp3", blob: original.blob, ttsReceipts: [ receiptFor(0) ] }
  const sealed = { ...artifact, ...(await audioSeals(source, artifact, cacheMaterial)) }
  assert.equal(await storedAudioUse(source, sealed, cacheMaterial), true)
  const replaced = trackedBlob(6)
  assert.equal(await storedAudioUse(source, { ...sealed, blob: replaced.blob }, cacheMaterial), false)
  assert.equal(replaced.reads, 1)
  const changedText = structuredClone(source)
  changedText.document.chapters[0].text = "other"
  assert.equal(await storedAudioUse(changedText, sealed, cacheMaterial), false)
  const otherChapterEdited = structuredClone(source)
  otherChapterEdited.document.chapters[1].text = "other"
  assert.equal(await storedAudioUse(otherChapterEdited, sealed, cacheMaterial), true, "the seal covers its own chapter and the book metadata only")
})

test("audio sealed over the whole serialized document keeps verifying", async () => {
  const source = { document: bookOf("legacy"), preferences, language: "pt-BR" }
  const artifact = { chapterIndex: 2, name: "chapter-3.mp3", blob: new Blob([ new Uint8Array(4) ]), ttsReceipts: [ receiptFor(2) ] }
  const sealed = { ...artifact, ...(await (identity.legacyAudioSeals ?? audioSeals)(source, artifact, cacheMaterial)) }
  assert.equal(sealed.identityScheme, undefined)
  assert.equal(await storedAudioUse(source, sealed, cacheMaterial), true)
  assert.equal(await storedAudioUse(source, { ...sealed, blob: new Blob([ new Uint8Array([ 1, 2, 3, 4 ]) ]) }, cacheMaterial), false)
})
