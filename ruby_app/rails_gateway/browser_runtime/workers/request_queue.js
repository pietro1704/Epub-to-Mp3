// Serial request queue for the Piper worker. A worker runs one synthesis at a
// time; a cancel message names a request id. A queued request that was
// cancelled is skipped without work, and a running one is told it was
// cancelled so it can drop its reply. Cancelling never interrupts the running
// ONNX call (that cannot be aborted), it only keeps stale audio from leaving.

/**
 * @template {{requestId: number}} T
 * @param {(request: T, isCancelled: () => boolean) => Promise<void>} handler
 */
export function createRequestQueue(handler) {
  /** @type {Set<number>} */
  const cancelled = new Set()
  /** @type {Set<number>} */
  const pending = new Set()
  /** @type {Promise<void>} */
  let tail = Promise.resolve()
  return {
    /** @param {T} request */
    push(request) {
      pending.add(request.requestId)
      const run = async () => {
        try {
          if (cancelled.has(request.requestId)) return
          await handler(request, () => cancelled.has(request.requestId))
        } finally {
          cancelled.delete(request.requestId)
          pending.delete(request.requestId)
        }
      }
      tail = tail.then(run, run)
      return tail
    },
    /** @param {number} requestId */
    cancel(requestId) { if (pending.has(requestId)) cancelled.add(requestId) },
  }
}
