// Durable browser job storage. Port of the former React client's BrowserJobStore.ts (removed in the Rails cutover).
// The database name and the `jobs` store with its key path are shared with the
// former React client (ADR 3.4); browsers that used it keep their stored jobs,
// so these must not change. Version 2 adds the `chapters` store: the job record
// no longer carries chapter audio, each finished chapter is its own record
// keyed [jobId, chapterIndex] and written once (audit M-08). Version 1 records
// with inline audio keep restoring and are rewritten on their next save.
// Version 3 adds the `documents` store: the book text is written once, keyed by
// the digest of its content, and each job record only names it (`documentKey`).
// Records with an inline `document` keep restoring and move over on their next save.

export const JOB_DATABASE = "ebook-tts.jobs.v1"
export const JOB_DATABASE_VERSION = 3
export const JOB_OBJECT_STORE = "jobs"
export const CHAPTER_OBJECT_STORE = "chapters"
export const DOCUMENT_OBJECT_STORE = "documents"

/**
 * @typedef {import("./audio_identity.js").StoredAudio} StoredAudio
 * @typedef {{version: 2, chapter_index: number, text_offset: number}} ListeningPosition
 */
/**
 * @typedef {object} StoredJob
 * @property {string} jobId
 * @property {string} [bookId]
 * @property {any} snapshot
 * @property {any} document
 * @property {string} [documentKey] content identity of the stored book text (IndexedDB only)
 * @property {any} preferences
 * @property {string} language
 * @property {string} [policyState]
 * @property {ListeningPosition} [listeningPosition]
 * @property {StoredAudio[]} audio
 */
/**
 * @typedef {object} JobStore
 * @property {() => Promise<StoredJob[]>} list
 * @property {(job: StoredJob) => Promise<void>} save
 * @property {(jobId: string) => Promise<void>} remove
 */

/**
 * Blobs are immutable and shared; every other field is copied so neither the
 * caller nor a later reader can mutate what was stored.
 * @param {StoredAudio} audio
 * @returns {StoredAudio}
 */
function copyAudio(audio) {
  return {
    ...audio,
    blob: audio.blob,
    ...(audio.chunks ? { chunks: structuredClone(audio.chunks) } : {}),
    ...(audio.ttsReceipts ? { ttsReceipts: structuredClone(audio.ttsReceipts) } : {}),
  }
}

/**
 * Every job field except the chapter audio, and except the book text when `withDocument` is false.
 * @param {StoredJob} job
 * @param {boolean} [withDocument]
 * @returns {Omit<StoredJob, "audio">}
 */
function copyJobFields(job, withDocument = true) {
  return {
    jobId: job.jobId,
    ...(job.bookId ? { bookId: job.bookId } : {}),
    snapshot: structuredClone(job.snapshot),
    ...(withDocument ? { document: structuredClone(job.document) } : {}),
    preferences: structuredClone(job.preferences),
    language: job.language,
    ...(job.listeningPosition ? { listeningPosition: structuredClone(job.listeningPosition) } : {}),
    ...(job.policyState ? { policyState: job.policyState } : {}),
  }
}

/** @type {WeakMap<object, string>} content identity of each document object already hashed or restored */
const documentKeys = new WeakMap()

/**
 * Content identity of the book text: hashed once per document object, since a stored
 * document is never edited in place.
 * @param {object} document
 */
async function documentKeyOf(document) {
  let key = documentKeys.get(document)
  if (!key) {
    const bytes = new TextEncoder().encode(JSON.stringify(document))
    key = Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)), (byte) => byte.toString(16).padStart(2, "0")).join("")
    documentKeys.set(document, key)
  }
  return key
}

/** @param {StoredJob} job @returns {StoredJob} */
function copyJob(job) {
  return { ...copyJobFields(job), audio: job.audio.map(copyAudio) }
}

/**
 * Stored audio is replaced as a whole, never edited in place, so equal fields mean
 * the chapter record already in the database is current.
 * @param {StoredAudio} first
 * @param {StoredAudio} second
 */
function sameAudio(first, second) {
  const keys = Object.keys(first)
  return keys.length === Object.keys(second).length &&
    keys.every((key) => first[/** @type {keyof StoredAudio} */ (key)] === second[/** @type {keyof StoredAudio} */ (key)])
}

/** @param {string} jobId */
const chapterRange = (jobId) => IDBKeyRange.bound([ jobId, -Infinity ], [ jobId, Infinity ])

/** @param {unknown} error */
function storageError(error) {
  if (error instanceof Error && error.name === "QuotaExceededError")
    return new Error(
      "Browser audiobook storage quota exceeded. Free space and retry; conversion progress could not be saved.",
      { cause: error })
  return new Error(
    "Browser audiobook storage is unavailable. Enable IndexedDB storage for this site and retry.",
    { cause: error })
}

/**
 * IndexedDB-backed store. A resolved save means the transaction committed.
 * @implements {JobStore}
 */
export class IndexedDBJobStore {
  /** @param {IDBFactory | undefined} [factory] */
  constructor(factory = globalThis.indexedDB) {
    this.factory = factory
    /** @type {Promise<IDBDatabase> | undefined} */
    this.connection = undefined
    /**
     * What the database holds per job, so a save writes only chapters that changed.
     * @type {Map<string, Map<number, StoredAudio>>}
     */
    this.committed = new Map()
    /**
     * The book text each job's stored record names, and the jobs naming each stored text, so a
     * save writes a text only when no stored job has it and a removal drops it when none is left.
     * @type {Map<string, string>}
     */
    this.documentOf = new Map()
    /** @type {Map<string, Set<string>>} */
    this.documentOwners = new Map()
    /** Writes are decided against committed state, so they run one at a time. @type {Promise<unknown>} */
    this.writes = Promise.resolve()
  }

  /** @returns {Promise<IDBDatabase>} */
  open() {
    this.connection ??= new Promise((resolve, reject) => {
      if (!this.factory) {
        reject(storageError(new Error("IndexedDB is not available")))
        return
      }
      let rejected = false
      /** @type {IDBOpenDBRequest} */
      let request
      try {
        request = this.factory.open(JOB_DATABASE, JOB_DATABASE_VERSION)
      } catch (error) {
        reject(storageError(error))
        return
      }
      request.onupgradeneeded = () => {
        if (!request.result.objectStoreNames.contains(JOB_OBJECT_STORE))
          request.result.createObjectStore(JOB_OBJECT_STORE, { keyPath: "jobId" })
        if (!request.result.objectStoreNames.contains(CHAPTER_OBJECT_STORE))
          request.result.createObjectStore(CHAPTER_OBJECT_STORE, { keyPath: [ "jobId", "chapterIndex" ] })
        if (!request.result.objectStoreNames.contains(DOCUMENT_OBJECT_STORE))
          request.result.createObjectStore(DOCUMENT_OBJECT_STORE, { keyPath: "documentKey" })
      }
      request.onerror = () => {
        rejected = true
        reject(storageError(request.error))
      }
      request.onblocked = () => {
        rejected = true
        reject(new Error("Browser audiobook storage is blocked by another tab. Close the other tab and retry."))
      }
      request.onsuccess = () => {
        if (rejected) {
          request.result.close()
          return
        }
        const database = request.result
        database.onversionchange = () => {
          database.close()
          this.connection = undefined
        }
        resolve(database)
      }
    }).catch((error) => {
      this.connection = undefined
      throw error
    })
    return /** @type {Promise<IDBDatabase>} */ (this.connection)
  }

  /**
   * Runs `operation` in one transaction over the three stores. It issues the requests and
   * may return a function that builds the result once the transaction committed.
   * @template T
   * @param {IDBTransactionMode} mode
   * @param {(jobs: IDBObjectStore, chapters: IDBObjectStore, documents: IDBObjectStore) => (() => T) | void} operation
   * @returns {Promise<T>}
   */
  async transaction(mode, operation) {
    const database = await this.open()
    return new Promise((resolve, reject) => {
      /** @type {IDBTransaction} */
      let transaction
      try {
        transaction = database.transaction([ JOB_OBJECT_STORE, CHAPTER_OBJECT_STORE, DOCUMENT_OBJECT_STORE ], mode)
      } catch (error) {
        reject(storageError(error))
        return
      }
      /** @type {(() => T) | void} */
      let result
      transaction.oncomplete = () => {
        try {
          resolve(/** @type {T} */ (result ? result() : undefined))
        } catch (error) {
          reject(error)
        }
      }
      transaction.onabort = () => reject(storageError(transaction.error))
      transaction.onerror = () => reject(storageError(transaction.error))
      try {
        result = operation(transaction.objectStore(JOB_OBJECT_STORE), transaction.objectStore(CHAPTER_OBJECT_STORE), transaction.objectStore(DOCUMENT_OBJECT_STORE))
      } catch (error) {
        try {
          transaction.abort()
        } catch {
          // The transaction may already be inactive.
        }
        reject(storageError(error))
      }
    })
  }

  /**
   * @template T
   * @param {() => Promise<T>} write
   * @returns {Promise<T>}
   */
  serialized(write) {
    const run = this.writes.then(write)
    this.writes = run.catch(() => undefined)
    return run
  }

  /**
   * @param {string} jobId
   * @param {string | undefined} key
   */
  trackDocument(jobId, key) {
    const previous = this.documentOf.get(jobId)
    if (previous === key) return
    if (previous) {
      const owners = this.documentOwners.get(previous)
      owners?.delete(jobId)
      if (!owners?.size) this.documentOwners.delete(previous)
    }
    if (!key) {
      this.documentOf.delete(jobId)
      return
    }
    this.documentOf.set(jobId, key)
    this.documentOwners.set(key, (this.documentOwners.get(key) ?? new Set()).add(jobId))
  }

  async list() {
    const { records, rows, texts } = await this.transaction("readonly", (jobs, chapters, documents) => {
      const records = jobs.getAll()
      const rows = chapters.getAll()
      const texts = documents.getAll()
      return () => ({ records: records.result, rows: rows.result, texts: texts.result })
    })
    const documentsByKey = new Map(texts.map((/** @type {{documentKey: string, document: any}} */ row) => [ row.documentKey, row.document ]))
    /** @type {Map<string, StoredAudio[]>} */
    const byJob = new Map()
    for (const { jobId, ...audio } of rows) byJob.set(jobId, [ ...(byJob.get(jobId) ?? []), audio ])
    return records.flatMap((/** @type {StoredJob} */ record) => {
      // A record before version 3 carries its text inline; a record whose text is gone cannot restore.
      const document = record.document ?? documentsByKey.get(/** @type {string} */ (record.documentKey))
      if (!document) return []
      // A version 1 record carries its audio inline; anything else keeps it per chapter.
      const inline = record.audio?.length > 0
      const { documentKey, ...fields } = record
      const job = copyJob({ ...fields, document: record.document ? document : undefined, audio: inline ? record.audio : (byJob.get(record.jobId) ?? []) })
      job.document = document
      job.audio.sort((first, second) => first.chapterIndex - second.chapterIndex)
      if (!inline) this.committed.set(job.jobId, new Map(job.audio.map((audio) => [ audio.chapterIndex, { ...audio } ])))
      if (documentKey && !record.document) {
        documentKeys.set(document, documentKey)
        this.trackDocument(job.jobId, documentKey)
      }
      return [ job ]
    })
  }

  /** @param {StoredJob} job */
  save(job) {
    return this.serialized(async () => {
      const documentKey = await documentKeyOf(job.document)
      const record = { ...copyJobFields(job, false), documentKey, audio: [] }
      const writeDocument = !this.documentOwners.has(documentKey)
      const previousKey = this.documentOf.get(job.jobId)
      const known = this.committed.get(job.jobId) ?? new Map()
      /** @type {Map<number, StoredAudio>} */
      const current = new Map()
      /** @type {StoredAudio[]} */
      const changed = []
      for (const audio of job.audio) {
        const previous = known.get(audio.chapterIndex)
        if (previous && sameAudio(previous, audio)) {
          current.set(audio.chapterIndex, previous)
          continue
        }
        changed.push(copyAudio(audio))
        current.set(audio.chapterIndex, { ...audio })
      }
      const retired = [ ...known.keys() ].filter((index) => !current.has(index))
      await this.transaction("readwrite", (jobs, chapters, documents) => {
        if (writeDocument) documents.put({ documentKey, document: job.document })
        jobs.put(record)
        if (previousKey && previousKey !== documentKey && this.documentOwners.get(previousKey)?.size === 1) documents.delete(previousKey)
        for (const audio of changed) chapters.put({ jobId: job.jobId, ...audio })
        for (const index of retired) chapters.delete([ job.jobId, index ])
      })
      this.committed.set(job.jobId, current)
      this.trackDocument(job.jobId, documentKey)
    })
  }

  /** @param {string} jobId */
  remove(jobId) {
    return this.serialized(async () => {
      const key = this.documentOf.get(jobId)
      await this.transaction("readwrite", (jobs, chapters, documents) => {
        jobs.delete(jobId)
        chapters.delete(chapterRange(jobId))
        if (key && this.documentOwners.get(key)?.size === 1) documents.delete(key)
      })
      this.committed.delete(jobId)
      this.trackDocument(jobId, undefined)
    })
  }
}

/**
 * Explicit in-memory adapter for tests and the fixture worker; production
 * never falls back to it silently.
 * @implements {JobStore}
 */
export class MemoryJobStore {
  constructor() {
    /** @type {Map<string, StoredJob>} */
    this.jobs = new Map()
  }

  async list() { return [ ...this.jobs.values() ].map(copyJob) }

  /** @param {StoredJob} job */
  async save(job) { this.jobs.set(job.jobId, copyJob(job)) }

  /** @param {string} jobId */
  async remove(jobId) { this.jobs.delete(jobId) }
}
