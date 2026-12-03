// Durable browser job storage. Port of the former React client's BrowserJobStore.ts (removed in the Rails cutover).
// The database name and the `jobs` store with its key path are shared with the
// former React client (ADR 3.4); browsers that used it keep their stored jobs,
// so these must not change. Version 2 adds the `chapters` store: the job record
// no longer carries chapter audio, each finished chapter is its own record
// keyed [jobId, chapterIndex] and written once (audit M-08). Version 1 records
// with inline audio keep restoring and are rewritten on their next save.

export const JOB_DATABASE = "ebook-tts.jobs.v1"
export const JOB_DATABASE_VERSION = 2
export const JOB_OBJECT_STORE = "jobs"
export const CHAPTER_OBJECT_STORE = "chapters"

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
 * Every job field except the chapter audio.
 * @param {StoredJob} job
 * @returns {Omit<StoredJob, "audio">}
 */
function copyJobFields(job) {
  return {
    jobId: job.jobId,
    ...(job.bookId ? { bookId: job.bookId } : {}),
    snapshot: structuredClone(job.snapshot),
    document: structuredClone(job.document),
    preferences: structuredClone(job.preferences),
    language: job.language,
    ...(job.listeningPosition ? { listeningPosition: structuredClone(job.listeningPosition) } : {}),
    ...(job.policyState ? { policyState: job.policyState } : {}),
  }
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
   * Runs `operation` in one transaction over both stores. It issues the requests and
   * may return a function that builds the result once the transaction committed.
   * @template T
   * @param {IDBTransactionMode} mode
   * @param {(jobs: IDBObjectStore, chapters: IDBObjectStore) => (() => T) | void} operation
   * @returns {Promise<T>}
   */
  async transaction(mode, operation) {
    const database = await this.open()
    return new Promise((resolve, reject) => {
      /** @type {IDBTransaction} */
      let transaction
      try {
        transaction = database.transaction([ JOB_OBJECT_STORE, CHAPTER_OBJECT_STORE ], mode)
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
        result = operation(transaction.objectStore(JOB_OBJECT_STORE), transaction.objectStore(CHAPTER_OBJECT_STORE))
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

  async list() {
    const { records, rows } = await this.transaction("readonly", (jobs, chapters) => {
      const records = jobs.getAll()
      const rows = chapters.getAll()
      return () => ({ records: records.result, rows: rows.result })
    })
    /** @type {Map<string, StoredAudio[]>} */
    const byJob = new Map()
    for (const { jobId, ...audio } of rows) byJob.set(jobId, [ ...(byJob.get(jobId) ?? []), audio ])
    return records.map((/** @type {StoredJob} */ record) => {
      // A version 1 record carries its audio inline; anything else keeps it per chapter.
      const inline = record.audio?.length > 0
      const job = copyJob({ ...record, audio: inline ? record.audio : (byJob.get(record.jobId) ?? []) })
      job.audio.sort((first, second) => first.chapterIndex - second.chapterIndex)
      if (!inline) this.committed.set(job.jobId, new Map(job.audio.map((audio) => [ audio.chapterIndex, { ...audio } ])))
      return job
    })
  }

  /** @param {StoredJob} job */
  save(job) {
    return this.serialized(async () => {
      const record = { ...copyJobFields(job), audio: [] }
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
      await this.transaction("readwrite", (jobs, chapters) => {
        jobs.put(record)
        for (const audio of changed) chapters.put({ jobId: job.jobId, ...audio })
        for (const index of retired) chapters.delete([ job.jobId, index ])
      })
      this.committed.set(job.jobId, current)
    })
  }

  /** @param {string} jobId */
  remove(jobId) {
    return this.serialized(async () => {
      await this.transaction("readwrite", (jobs, chapters) => {
        jobs.delete(jobId)
        chapters.delete(chapterRange(jobId))
      })
      this.committed.delete(jobId)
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
