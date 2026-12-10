// Page-side client of the inspection module worker. Replies are matched by
// request id; a worker failure rejects every request in flight and the next
// request starts a fresh worker.

/**
 * @param {() => Worker} createWorker
 * @returns {(kind: "epub" | "reader" | "pdf", file: File) => Promise<any>}
 */
export function createInspectionClient(createWorker) {
  /** @type {Worker | undefined} */
  let worker
  let sequence = 0
  /** @type {Map<number, {resolve: (document: any) => void, reject: (error: Error) => void}>} */
  const pending = new Map()

  const retire = (/** @type {Error} */ error) => {
    const dead = worker
    worker = undefined
    dead?.terminate()
    for (const request of pending.values()) request.reject(error)
    pending.clear()
  }

  const start = () => {
    const created = createWorker()
    created.onmessage = ({ data }) => {
      const request = pending.get(data?.requestId)
      if (data?.version !== 1 || !request) return
      pending.delete(data.requestId)
      if (data.error !== undefined) request.reject(new Error(data.error))
      else request.resolve(data.document)
    }
    created.onerror = (event) => retire(new Error(event?.message || "The inspection worker failed."))
    created.onmessageerror = () => retire(new Error("The inspection worker sent an unreadable reply."))
    return created
  }

  return (kind, file) => new Promise((resolve, reject) => {
    const requestId = ++sequence
    pending.set(requestId, { resolve, reject })
    try {
      worker ??= start()
      worker.postMessage({ version: 1, requestId, kind, file })
    } catch (error) {
      pending.delete(requestId)
      reject(error instanceof Error ? error : new Error(String(error)))
    }
  })
}
