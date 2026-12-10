// Application state of the conversion workspace: the active job, the batch
// queue, the event log and the tab intent. Port of the state the React hooks
// keep (useConversionQueue, useConversionState, useWorkspaceIntents,
// ConversionCache's pending batch). Stimulus controllers subscribe and render;
// they never hold conversion state themselves (ADR 3.2).

import { estimateEtaSeconds } from "runtime/conversion_eta"
import { isTerminal } from "runtime/job_execution"

/**
 * @typedef {import("./conversion_client.js").ConversionClient} ConversionClient
 * @typedef {import("./conversion_client.js").SubmitRequest} SubmitRequest
 * @typedef {SubmitRequest & {fileName?: string, keepTab?: boolean}} BatchItem
 * @typedef {{id: string, state: string, attempt?: number}} QueueEntry
 * @typedef {{entries: QueueEntry[], summary: {order: string[], next: string | null, queued: number, paused?: number}}} QueueProjection
 * @typedef {{at: number, key: string, params?: Record<string, string | number>}} LogEntry
 * @typedef {"setup" | "progress" | "downloads"} Tab
 * @typedef {object} WorkspaceState
 * @property {"idle" | "converting" | "finished" | "failed" | "cancelled"} phase
 * @property {string | undefined} [activeBookId] identity of the source in this page’s book queue
 * @property {string | undefined} activeJobId
 * @property {any} snapshot latest snapshot of the active job
 * @property {{index: number, total: number} | undefined} batchPosition set while a batch of two or more runs
 * @property {BatchItem[]} queue books waiting after the active one
 * @property {boolean} queuePaused
 * @property {LogEntry[]} log
 * @property {Tab} tab
 * @property {boolean} canViewProgress
 * @property {string} [viewedDownloadId] finished job explicitly selected from the library
 * @property {boolean} canViewDownloads
 * @property {{total: number, needsFiles: number} | null} savedBatch batch left by a previous page
 * @property {string | undefined} error submit-time failure shown as an alert
 * @property {import("./conversion_eta.js").EtaReading | undefined} eta latest client estimate (P-27)
 * @property {boolean} cancelling a cancel was requested and the job has not stopped yet
 * @property {number} storedRevision bumped whenever a stored job is removed
 */

export const PENDING_BATCH_KEY = "ebook-tts-pending-batch"
export const LOG_LIMIT = 500

/** @param {string} state */
const phaseFor = (state) =>
  state === "finished" ? "finished" : state === "failed" ? "failed" : state === "cancelled" ? "cancelled" : "converting"

export class ConversionWorkspace {
  /**
   * @param {{client: ConversionClient, reduceQueue?: (input: string) => string, storage?: Pick<Storage, "getItem" | "setItem" | "removeItem">, now?: () => number, pollIntervalMs?: number}} dependencies
   */
  constructor({ client, reduceQueue, storage, now = () => Date.now(), pollIntervalMs = 100 }) {
    this.client = client
    this.storage = storage
    this.now = now
    this.pollIntervalMs = pollIntervalMs
    /** @type {Set<(state: WorkspaceState) => void>} */
    this.listeners = new Set()
    this.reduceQueue = reduceQueue
    /** @type {QueueProjection} */
    this.batch = { entries: [], summary: { order: [], next: null, queued: 0 } }
    /** @type {Map<string, BatchItem>} Browser request objects never cross the JSON boundary. */
    this.requests = new Map()
    this.queueSequence = 0
    this.draining = false
    this.skippingJobId = undefined
    this.processed = 0
    /** @type {WorkspaceState} */
    this.state = {
      phase: "idle", activeJobId: undefined, snapshot: undefined, batchPosition: undefined, queue: [], queuePaused: false,
      log: [], tab: "setup", canViewProgress: false, canViewDownloads: false, savedBatch: this.loadSavedBatch(), error: undefined,
      eta: undefined, cancelling: false, storedRevision: 0,
    }
    /** Jobs cancelled from this page; they are deleted once their loop stops (P-24). */
    this.removeWhenCancelled = new Set()
    this.sessionDownloads = new Set()
  }

  /** @param {(state: WorkspaceState) => void} listener */
  subscribe(listener) {
    this.listeners.add(listener)
    listener(this.state)
    return () => { this.listeners.delete(listener) }
  }

  /** @param {Partial<WorkspaceState>} values */
  update(values) {
    this.state = { ...this.state, ...values, queue: [ ...this.queue ], queuePaused: this.queuePaused }
    for (const listener of this.listeners) listener(this.state)
  }

  get waitingEntries() {
    const waiting = new Map(this.batch.entries.filter(({ state }) => state === "queued" || state === "paused")
      .map((entry) => [ entry.id, entry ]))
    return this.batch.summary.order.flatMap((id) => {
      const entry = waiting.get(id)
      return entry ? [ entry ] : []
    })
  }

  get queue() {
    return this.waitingEntries.flatMap(({ id }) => {
      const item = this.requests.get(id)
      return item ? [ item ] : []
    })
  }

  get queuePaused() {
    return this.batch.summary.queued === 0 && (this.batch.summary.paused ?? 0) > 0
  }

  /** @param {Array<{type: string, [key: string]: unknown}>} events */
  applyQueue(events) {
    if (!events.length) return
    if (!this.reduceQueue) throw new Error("The converter runtime does not provide the conversion queue.")
    this.batch = JSON.parse(this.reduceQueue(JSON.stringify({ state: { entries: this.batch.entries }, events })))
  }

  /** @param {BatchItem[]} items @param {boolean} [paused] */
  addQueueItems(items, paused = false) {
    const events = []
    for (const item of items) {
      const id = String(++this.queueSequence)
      this.requests.set(id, item)
      events.push({ type: "add", entry: {
        id, title: item.document.bookTitle ?? item.fileName ?? "", source: item.bookId ?? item.fileName ?? id,
      } })
      if (paused) events.push({ type: "pause", id })
    }
    this.applyQueue(events)
  }

  /** @param {string} key @param {Record<string, string | number>} [params] */
  record(key, params) {
    const log = [ ...this.state.log, { at: this.now(), key, ...(params ? { params } : {}) } ].slice(-LOG_LIMIT)
    this.update({ log })
  }

  /** @param {Tab} tab */
  selectTab(tab) {
    if ((tab === "progress" && !this.state.canViewProgress) || (tab === "downloads" && !this.state.canViewDownloads)) return
    this.update({ tab })
  }

  /** Show stored audio without changing the job being converted or tracked. @param {string} jobId */
  viewDownloads(jobId) {
    this.update({ viewedDownloadId: jobId === this.state.activeJobId ? undefined : jobId, canViewDownloads: true, tab: "downloads" })
  }

  returnToCurrentDownloads({ keepTab = false } = {}) {
    const canViewDownloads = this.state.phase === "finished" || Boolean(this.state.snapshot?.outputs?.length)
    const defaultTab = canViewDownloads ? "downloads" : "setup"
    this.update({
      viewedDownloadId: undefined, canViewDownloads,
      tab: keepTab && this.state.tab !== "downloads" ? this.state.tab : defaultTab,
    })
  }

  resetConversion() {
    if (this.draining || this.state.phase === "converting") return false
    this.batch = { entries: [], summary: { order: [], next: null, queued: 0 } }
    this.requests.clear()
    this.sessionDownloads.clear()
    this.clearPendingBatch()
    this.update({
      phase: "idle", activeJobId: undefined, activeBookId: undefined, viewedDownloadId: undefined,
      snapshot: undefined, batchPosition: undefined, savedBatch: null, log: [], tab: "setup",
      canViewProgress: false, canViewDownloads: false, eta: undefined, cancelling: false, error: undefined,
    })
    return true
  }

  /** @param {string} jobId @param {boolean} [keepTab] */
  publishDownloads(jobId, keepTab) {
    this.sessionDownloads.add(jobId)
    this.update({ viewedDownloadId: undefined, canViewDownloads: true, tab: keepTab ? this.state.tab : "downloads" })
  }

  /**
   * Starts a new batch; the first item runs now, the rest in order (P-16, P-17).
   * @param {BatchItem[]} items
   */
  async submit(items) {
    if (!items.length) return
    this.removeWaitingItems()
    this.addQueueItems(items)
    if (!this.draining) this.processed = 0
    this.savePendingBatch()
    this.update({ savedBatch: null, error: undefined })
    await this.drain()
  }

  /** Adds books to the running batch; they run after the current one. @param {BatchItem[]} items */
  async enqueue(items) {
    if (!items.length) return
    this.addQueueItems(items, this.queuePaused)
    this.savePendingBatch()
    this.update({})
    await this.drain()
  }

  async drain() {
    if (this.draining) return
    this.draining = true
    try {
      while (this.batch.summary.next) {
        const id = this.batch.summary.next
        const item = this.requests.get(id)
        if (!item) throw new Error("The next conversion has no browser request.")
        this.savePendingBatch()
        this.applyQueue([{ type: "start", id }])
        const entry = this.batch.entries.find((entry) => entry.id === id)
        if (entry?.state !== "running") throw new Error("The converter queue did not start its next item.")
        const attempt = entry.attempt ?? 0
        const index = this.processed + 1
        const total = index + this.queue.length
        this.update({ batchPosition: total > 1 ? { index, total } : undefined })
        const snapshot = await this.run(item, { id, attempt })
        const { state, jobId, error } = snapshot
        const wasSkipped = jobId !== undefined && jobId === this.skippingJobId
        if (wasSkipped) this.skippingJobId = undefined
        if (state === "finished") this.applyQueue([{ type: "complete", id, attempt, job_id: jobId }])
        else if (state === "cancelled") this.applyQueue([{ type: "cancel", id, attempt }])
        else this.applyQueue([{ type: "fail", id, attempt, error: error ?? "" }])
        this.requests.delete(id)
        if (state === "cancelled" && !wasSkipped) {
          this.applyQueue(this.waitingEntries.map(({ id }) => ({ type: "pause", id })))
          this.savePendingBatch()
          this.record("batch_cancelled", { remaining: this.queue.length })
          this.update({ tab: "setup" })
          break
        }
        this.processed += 1
      }
    } finally {
      this.draining = false
      this.savePendingBatch()
      this.processed = 0
      this.update({ batchPosition: this.queue.length ? this.state.batchPosition : undefined })
    }
  }

  /** @param {BatchItem} item @param {{id: string, attempt: number}} identity */
  async run(item, identity) {
    let jobId
    try {
      ({ jobId } = await this.client.submit(item))
    } catch (error) {
      const message = String(/** @type {any} */ (error)?.message ?? error)
      this.record("job_rejected", { message })
      this.update({ error: message, phase: this.state.activeJobId ? this.state.phase : "idle" })
      return { state: "failed", jobId: undefined, error: message }
    }
    this.record("job_started", { title: item.document.bookTitle ?? item.fileName ?? "" })
    this.update({
      activeJobId: jobId, activeBookId: item.bookId, snapshot: undefined, viewedDownloadId: undefined, phase: "converting", canViewProgress: true, canViewDownloads: false, tab: item.keepTab ? this.state.tab : "progress", error: undefined,
      eta: undefined, cancelling: false,
    })
    const snapshot = await this.follow(jobId, true, identity)
    if (snapshot.state === "cancelled" && this.removeWhenCancelled.delete(jobId)) await this.removeJob(jobId).catch(() => undefined)
    if (this.state.activeJobId === jobId) {
      if (snapshot.state === "finished") this.publishDownloads(jobId, item.keepTab)
      else if (snapshot.state === "cancelled" && this.skippingJobId !== jobId) this.update({ tab: "setup" })
    }
    return { state: snapshot.state, jobId, error: snapshot.error }
  }

  /**
   * Polls one job into the state: flow events, state transitions for the log,
   * phase, and a new ETA reading whenever progress moves (P-27, P-28).
   * @param {string} jobId @param {boolean} logEvents @param {{id: string, attempt: number}} [identity]
   */
  follow(jobId, logEvents, identity) {
    const startedAt = this.now()
    let seenEvents = 0
    let lastState = ""
    let lastProgress = -1
    return this.client.poll(jobId, {
      intervalMs: this.pollIntervalMs,
      onSnapshot: (next) => {
        if (this.state.activeJobId !== jobId) return
        if (logEvents) {
          for (const event of (next.events ?? []).slice(seenEvents)) this.record("job_event", { message: event })
          seenEvents = next.events?.length ?? 0
        }
        if (next.state !== lastState) {
          lastState = next.state
          if (logEvents) this.record(`job_${next.state}`, next.error ? { message: next.error } : undefined)
        }
        const progress = next.progressPercent ?? 0
        /** @type {Partial<WorkspaceState>} */
        const values = { snapshot: next, phase: phaseFor(next.state) }
        if (progress !== lastProgress) {
          lastProgress = progress
          if (identity && Number.isFinite(progress)) {
            this.applyQueue([{ type: "progress", ...identity, ratio: progress / 100 }])
          }
          const seconds = estimateEtaSeconds(next, startedAt, this.now())
          values.eta = typeof seconds === "number" ? { seconds, at: this.now() } : undefined
        }
        if (values.phase !== "converting") values.cancelling = false
        this.update(values)
      },
    })
  }

  /** Cancels the active job and pauses the batch (P-24). */
  async cancelCurrent() {
    const jobId = this.state.activeJobId
    if (!jobId) return
    this.removeWhenCancelled.add(jobId)
    this.update({ cancelling: true })
    await this.client.cancel(jobId)
  }

  /** Interrupted, failed and cancelled jobs kept in IndexedDB (P-20). */
  resumableJobs() { return this.client.getResumableJobs() }

  /**
   * Deletes a stored job and its audio (P-20).
   * @param {string} jobId
   * @param {(job: import("./job_repository.js").ConversionJob) => boolean} [canRemove]
   */
  async removeJob(jobId, canRemove) {
    const result = await this.client.removeJob(jobId, canRemove)
    if (result?.status === "busy") return result
    this.update({ storedRevision: this.state.storedRevision + 1 })
    return result
  }

  /** @param {string} bookId */
  async removeStoredBookAudio(bookId) {
    const jobs = (await this.client.getRecentJobs()).filter(job => job.bookId === bookId)
    const isTracked = jobId => this.state.activeJobId === jobId || this.state.activeBookId === bookId
    if (jobs.some(job => isTracked(job.jobId) || !isTerminal(job.state))) return "busy"

    for (const job of jobs) {
      if (!job.outputs?.some(output => output.sizeBytes > 0)) continue
      const result = await this.removeJob(job.jobId, live => live.bookId === bookId && !isTracked(job.jobId))
      if (result?.status === "busy") return "busy"
      if (this.state.viewedDownloadId === job.jobId) this.returnToCurrentDownloads({ keepTab: true })
    }
    return "removed"
  }

  /** Cancels the active job and continues with the next queued book (P-17). */
  async skipCurrent() {
    const jobId = this.state.activeJobId
    if (!jobId || !this.draining) return
    this.skippingJobId = jobId
    this.removeWhenCancelled.add(jobId)
    await this.client.cancel(jobId)
  }

  /** Resumes a paused batch. */
  async resumeQueue() {
    if (!this.queuePaused) return
    this.applyQueue(this.waitingEntries.map(({ id }) => ({ type: "resume", id })))
    this.update({})
    await this.drain()
  }

  removeWaitingItems() {
    const waiting = this.waitingEntries
    this.applyQueue(waiting.map(({ id }) => ({ type: "remove", id })))
    for (const { id } of waiting) this.requests.delete(id)
  }

  clearQueue() {
    this.removeWaitingItems()
    this.clearPendingBatch()
    this.update({})
  }

  /** @param {number} from @param {number} to */
  reorderQueue(from, to) {
    const waiting = this.waitingEntries
    if (!Number.isInteger(from) || !Number.isInteger(to) ||
        from < 0 || from >= waiting.length || to < 0 || to >= waiting.length) return
    this.applyQueue([{ type: "move", id: waiting[from].id, to }])
    this.savePendingBatch()
    this.update({})
  }

  /** Restarts an interrupted, failed or cancelled job and follows it (P-20, P-24). @param {string} jobId */
  async resumeJob(jobId) {
    const { status } = await this.client.resume(jobId)
    if (status !== "queued") return status
    this.record("job_resumed")
    this.update({ activeJobId: jobId, activeBookId: undefined, snapshot: undefined, viewedDownloadId: undefined, phase: "converting", canViewProgress: true, canViewDownloads: false, tab: "progress", eta: undefined, cancelling: false })
    const snapshot = await this.follow(jobId, false)
    if (this.state.activeJobId === jobId && snapshot.state === "finished") this.publishDownloads(jobId)
    return snapshot.state
  }

  /** The saved batch can only be dismissed; its books must be chosen again (ADR Q-07). */
  dismissSavedBatch() {
    this.clearPendingBatch()
    this.update({ savedBatch: null })
  }

  /**
   * The books not yet started (drain saves before taking the next one, so
   * that one is included), without File objects or book text.
   */
  savePendingBatch() {
    const pending = this.queue
    if (!pending.length) return this.clearPendingBatch()
    try {
      this.storage?.setItem(PENDING_BATCH_KEY, JSON.stringify({
        queue: pending.map((item) => ({
          fileName: item.fileName ?? "", bookTitle: item.document?.bookTitle ?? "", chapters: item.chapters ?? "",
          language: item.language ?? "", file: null,
        })),
        savedAt: this.now(),
      }))
    } catch { /* A full or blocked store only loses the reload banner. */ }
  }

  clearPendingBatch() {
    try { this.storage?.removeItem(PENDING_BATCH_KEY) } catch { /* See savePendingBatch. */ }
  }

  /** @returns {{total: number, needsFiles: number} | null} */
  loadSavedBatch() {
    try {
      const parsed = JSON.parse(this.storage?.getItem(PENDING_BATCH_KEY) ?? "null")
      if (!Array.isArray(parsed?.queue) || parsed.queue.length === 0) return null
      return {
        total: parsed.queue.length,
        needsFiles: parsed.queue.filter((/** @type {any} */ item) => !item || typeof item !== "object" || !item.file).length,
      }
    } catch {
      return null
    }
  }
}
