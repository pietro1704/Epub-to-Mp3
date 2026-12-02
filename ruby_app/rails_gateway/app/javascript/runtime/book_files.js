// Book bytes: Origin Private File System first, IndexedDB when OPFS is missing or fails a probe.
// An import checks the browser's free space first and fails with an actionable error.
export class InsufficientSpaceError extends Error {
  constructor(needed, available) {
    super(`Not enough browser storage: ${needed} bytes needed, ${available} available. Free space or remove books and try again.`)
    this.name = "InsufficientSpaceError"
    this.needed = needed
    this.available = available
  }
}

export function checkSpace(estimate, needed) {
  if (!Number.isFinite(estimate?.quota) || !Number.isFinite(estimate?.usage)) return { ok: true }
  const available = Math.max(0, estimate.quota - estimate.usage)
  return available >= needed ? { ok: true } : { ok: false, needed, available }
}

async function usable(backend) {
  if (!backend) return false
  const probe = `__probe__-${crypto.randomUUID()}`
  try {
    await backend.write(probe, new Blob())
    await backend.remove(probe)
    return true
  } catch { return false }
}

/** @param {{opfs?: object|null, idb?: object|null, estimate?: () => Promise<object>, persist?: () => Promise<boolean>}} options */
export async function createBookFiles({ opfs, idb, estimate, persist } = {}) {
  const [opfsUsable, idbUsable] = await Promise.all([ usable(opfs), usable(idb) ])
  const chosen = opfsUsable ? opfs : idbUsable ? idb : null
  if (!chosen) throw new Error("No usable browser storage for book files (OPFS and IndexedDB are unavailable).")
  // Keep books written by browsers and versions that used the IndexedDB fallback.
  const legacy = opfsUsable && idbUsable ? idb : null
  try { await persist?.() } catch { /* Persistence is a request, never a requirement. */ }
  return {
    backend: chosen === opfs ? "opfs" : "idb",
    async write(id, blob) {
      let estimated
      try { estimated = await estimate?.() } catch { /* Unknown space does not block an import. */ }
      const space = checkSpace(estimated, blob.size)
      if (!space.ok) throw new InsufficientSpaceError(space.needed, space.available)
      // A stored book may be re-queued under its existing ID after a reload.
      const destination = await legacy?.read(id) ? legacy : chosen
      await destination.write(id, blob)
    },
    async read(id) { return (await chosen.read(id)) ?? (legacy ? legacy.read(id) : null) },
    async remove(id) {
      await legacy?.remove(id)
      await chosen.remove(id)
    },
    async ids() {
      const [current, previous] = await Promise.all([ chosen.ids(), legacy?.ids() ?? [] ])
      return [ ...new Set([ ...current, ...previous ]) ]
    },
    async clear() {
      await legacy?.clear()
      await chosen.clear()
    }
  }
}

/** Browser backends; not exercised by the node tests. */
export function browserBackends(scope = globalThis) {
  const storage = scope.navigator?.storage
  const opfs = storage?.getDirectory ? {
    async dir() {
      this.root ??= storage.getDirectory().then(root => root.getDirectoryHandle("epub-to-mp3-books", { create: true }))
      return this.root
    },
    async write(id, blob) {
      const handle = await (await this.dir()).getFileHandle(id, { create: true })
      const stream = await handle.createWritable()
      await stream.write(blob)
      await stream.close()
    },
    async read(id) {
      try { return await (await (await this.dir()).getFileHandle(id)).getFile() } catch { return null }
    },
    async remove(id) {
      try { await (await this.dir()).removeEntry(id) }
      catch (error) {
        if (error?.name !== "NotFoundError") throw error
      }
    },
    async ids() { const names = []; for await (const name of (await this.dir()).keys()) names.push(name); return names },
    async clear() { for (const name of await this.ids()) await this.remove(name) }
  } : null
  const idb = scope.indexedDB ? idbBackend(scope.indexedDB) : null
  return { opfs, idb, estimate: () => storage?.estimate?.(), persist: () => storage?.persist?.() }
}

function idbBackend(indexedDB) {
  const open = () => new Promise((resolve, reject) => {
    const request = indexedDB.open("epub-to-mp3-books", 1)
    request.onupgradeneeded = () => request.result.createObjectStore("files")
    request.onsuccess = () => resolve(request.result)
    request.onerror = () => reject(request.error)
  })
  const run = async (mode, action) => {
    const db = await open()
    return new Promise((resolve, reject) => {
      const transaction = db.transaction("files", mode)
      const request = action(transaction.objectStore("files"))
      transaction.oncomplete = () => { db.close(); resolve(request?.result) }
      transaction.onabort = () => {
        db.close()
        reject(transaction.error ?? new DOMException("Book storage transaction was aborted.", "AbortError"))
      }
    })
  }
  return {
    write: (id, blob) => run("readwrite", store => store.put(blob, id)),
    read: async id => (await run("readonly", store => store.get(id))) ?? null,
    remove: id => run("readwrite", store => store.delete(id)),
    ids: async () => (await run("readonly", store => store.getAllKeys())) ?? [],
    clear: () => run("readwrite", store => store.clear())
  }
}
