// Shared fake IndexedDB for the job-storage cost tests: several object stores, keyed reads,
// key ranges, multi-request transactions, and a record of every put.
import assert from "node:assert/strict"

// IDBKeyRange is a browser global; the fake only needs its bounds.
globalThis.IDBKeyRange ??= { bound: (lower, upper) => ({ lower, upper }) }

const compare = (a, b) => {
  if (Array.isArray(a)) {
    for (let index = 0; index < Math.min(a.length, b.length); index++) {
      const order = compare(a[index], b[index])
      if (order) return order
    }
    return a.length - b.length
  }
  return a < b ? -1 : a > b ? 1 : 0
}

/** Bytes a put hands to IndexedDB: blob sizes plus the structured-clone text of the rest. */
function weigh(value) {
  let blobs = 0
  const text = JSON.stringify(value, (_key, field) => {
    if (field instanceof Blob) { blobs += field.size; return undefined }
    return field
  })
  return blobs + text.length
}

/**
 * An IndexedDB that supports several object stores, keyed reads, key ranges and
 * multi-request transactions, and records the bytes of every put.
 */
export function countingIndexedDB(seed = {}) {
  const stores = new Map(Object.entries(seed.stores ?? {}).map(([name, rows]) => [ name, new Map(rows.map((row) => [ JSON.stringify(seed.keys[name](row)), row ])) ]))
  const keyPaths = new Map(Object.entries(seed.keyPaths ?? {}))
  const written = []
  const keyOf = (name, value) => {
    const path = keyPaths.get(name)
    return Array.isArray(path) ? path.map((part) => value[part]) : value[path]
  }
  const within = (key, range) => compare(key, range.lower) >= 0 && compare(key, range.upper) <= 0
  const database = {
    objectStoreNames: { contains: (name) => stores.has(name) },
    createObjectStore(name, options) { stores.set(name, new Map()); keyPaths.set(name, options.keyPath) },
    close() {},
    transaction(names, mode) {
      const scope = [ names ].flat()
      const transaction = { error: null, mode }
      let pending = 0
      const settle = () => queueMicrotask(() => { if (pending === 0) transaction.oncomplete?.() })
      const request = (produce) => {
        const handle = {}
        pending++
        queueMicrotask(() => {
          handle.result = produce()
          handle.onsuccess?.()
          pending--
          settle()
        })
        return handle
      }
      transaction.abort = () => { transaction.onabort?.() }
      transaction.objectStore = (name) => {
        assert.ok(scope.includes(name), `store ${name} is outside the transaction scope ${scope}`)
        const rows = stores.get(name)
        const selected = (range) => [ ...rows.entries() ].filter(([ key ]) => !range || within(JSON.parse(key), range))
          .sort(([ a ], [ b ]) => compare(JSON.parse(a), JSON.parse(b)))
        return {
          getAll: (range) => request(() => selected(range).map(([ , value ]) => value)),
          get: (key) => request(() => rows.get(JSON.stringify(key))),
          put(value) {
            assert.equal(mode, "readwrite")
            return request(() => { const key = keyOf(name, value); written.push({ store: name, bytes: weigh(value) }); rows.set(JSON.stringify(key), value); return key })
          },
          delete(target) {
            assert.equal(mode, "readwrite")
            return request(() => {
              for (const [ key ] of selected(target?.lower === undefined ? undefined : target)) {
                if (target?.lower !== undefined || key === JSON.stringify(target)) rows.delete(key)
              }
            })
          },
        }
      }
      return transaction
    },
  }
  const factory = {
    open() {
      const handle = { result: database }
      queueMicrotask(() => { handle.onupgradeneeded?.({ oldVersion: seed.oldVersion ?? 0 }); handle.onsuccess?.() })
      return handle
    },
  }
  return { factory, stores, written, bytes: () => written.reduce((sum, put) => sum + put.bytes, 0) }
}
