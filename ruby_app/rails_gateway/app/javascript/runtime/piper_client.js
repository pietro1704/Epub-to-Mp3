// Page-side client of the Piper module worker. Port of
// the former React client's BrowserPiper.ts (removed in the Rails cutover): one segment at a time, a deadline per
// segment, and cancellation by request id: the worker (and the voice model it
// holds) stays alive across seeks, a {cancel: requestId} message lets it skip
// or drop the stale segment, and replies are matched by request id so a late
// answer can never resolve a newer request. The worker is terminated only on a
// voice change, a deadline, an error, a reply outside the contract or dispose().
// The worker speaks the version 2 message contract shared with the React worker.

export const DEFAULT_PIPER_MODEL = "pt_BR-faber-medium"
export const PIPER_DEADLINE_MS = 120_000

/**
 * @typedef {object} PiperSynthesis
 * @property {Uint8Array} audio MP3 bytes
 * @property {string} modelRevision
 * @property {string} voice
 * @property {import("./audio_identity.js").SentenceMark[]} [marks]
 */
/**
 * @typedef {object} PiperReply
 * @property {number} [version]
 * @property {number} [requestId]
 * @property {string} [modelId]
 * @property {string} [format]
 * @property {ArrayBuffer} [audio]
 * @property {string} [error]
 * @property {import("./audio_identity.js").SentenceMark[]} [marks]
 * @property {{modelRevision: string, voice: string}} [receipt]
 */

export class PiperClient {
  /**
   * @param {() => Worker} createWorker
   * @param {{deadlineMs?: number}} [options]
   */
  constructor(createWorker, { deadlineMs = PIPER_DEADLINE_MS } = {}) {
    this.createWorker = createWorker
    this.deadlineMs = deadlineMs
    /** @type {Worker | undefined} */
    this.worker = undefined
    /** Voice model the live worker has loaded. */
    this.workerModelId = undefined
    this.sequence = 0
    /** @type {{requestId: number, modelId: string, modelRevision?: string, timer: ReturnType<typeof setTimeout>, resolve: (value: PiperSynthesis) => void, reject: (error: Error) => void} | undefined} */
    this.pending = undefined
  }

  /**
   * @param {string} text
   * @param {string} [modelId]
   * @param {string} [modelRevision] when set, the reply must carry the same revision
   * @param {string} [voice]
   * @returns {Promise<PiperSynthesis>}
   */
  synthesize(text, modelId = DEFAULT_PIPER_MODEL, modelRevision, voice) {
    if (this.pending) return Promise.reject(new Error("A Piper segment is already active."))
    if (this.worker && this.workerModelId !== modelId) this.retire()
    const worker = this.worker ??= this.startWorker()
    this.workerModelId = modelId
    return new Promise((resolve, reject) => {
      const requestId = ++this.sequence
      const timer = setTimeout(() => {
        if (this.pending?.requestId === requestId) this.retire(new Error("Piper synthesis deadline exceeded."))
      }, this.deadlineMs)
      this.pending = { requestId, modelId, modelRevision, timer, resolve, reject }
      try {
        worker.postMessage({ version: 2, requestId, text, modelId, modelRevision, voice })
      } catch (error) {
        this.retire(error instanceof Error ? error : new Error(String(error)))
      }
    })
  }

  /**
   * Rejects the active segment and tells the worker to drop it. The worker and
   * its loaded voice stay alive for the next segment.
   */
  cancel(error = new Error("Piper synthesis cancelled.")) {
    const request = this.pending
    if (!request) return
    this.pending = undefined
    clearTimeout(request.timer)
    try {
      this.worker?.postMessage({ version: 2, cancel: request.requestId })
    } catch {
      this.retire()
    }
    request.reject(error)
  }

  /** Terminates the worker and rejects the active segment, if any. */
  retire(error = new Error("Piper synthesis cancelled.")) {
    this.worker?.terminate()
    this.worker = undefined
    this.workerModelId = undefined
    const request = this.pending
    this.pending = undefined
    if (request) {
      clearTimeout(request.timer)
      request.reject(error)
    }
  }

  /** Teardown: ends the worker and releases its voice model. */
  dispose() {
    this.retire()
  }

  /** @returns {Worker} */
  startWorker() {
    const worker = this.createWorker()
    worker.onmessage = ({ data }) => this.receive(worker, data)
    worker.onerror = ({ message }) => {
      if (this.worker === worker) this.retire(new Error(message))
    }
    return worker
  }

  /**
   * @param {Worker} worker
   * @param {PiperReply} data
   */
  receive(worker, data) {
    const request = this.pending
    if (this.worker !== worker || !request || data.requestId !== request.requestId) return
    clearTimeout(request.timer)
    this.pending = undefined
    const declared = data.version === 2 && data.format === "mp3" && data.audio && data.modelId === request.modelId &&
      (!request.modelRevision || data.receipt?.modelRevision === request.modelRevision)
    if (declared && data.audio) {
      request.resolve({ audio: new Uint8Array(data.audio), modelRevision: data.receipt?.modelRevision ?? "", voice: data.receipt?.voice ?? "0", ...(data.marks ? { marks: data.marks } : {}) })
      return
    }
    // A worker that answered outside the contract is not trusted again.
    this.worker?.terminate()
    this.worker = undefined
    this.workerModelId = undefined
    request.reject(new Error(data.error ?? "Piper returned no audio with the requested identity."))
  }
}
