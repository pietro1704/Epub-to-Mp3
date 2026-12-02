import assert from "node:assert/strict"
import test from "node:test"
import { InsufficientSpaceError, checkSpace, createBookFiles } from "../app/javascript/runtime/book_files.js"

// WEB-LIBRARY-16E: book bytes live in the Origin Private File System, falling back to IndexedDB, and an
// import first checks that the browser has room, with an actionable error when it does not.
const backend = name => {
  const files = new Map()
  return { name, files, write: async (id, blob) => { files.set(id, blob) }, read: async id => files.get(id) ?? null,
    remove: async id => { files.delete(id) }, ids: async () => [ ...files.keys() ], clear: async () => { files.clear() } }
}
const blob = size => ({ size })
const MB = 1024 * 1024

test("space check: enough room passes", () => assert.deepEqual(checkSpace({ usage: 10 * MB, quota: 500 * MB }, 20 * MB), { ok: true }))

test("space check: too little room reports what is needed and what is free", () => {
  const result = checkSpace({ usage: 490 * MB, quota: 500 * MB }, 20 * MB)
  assert.deepEqual(result, { ok: false, needed: 20 * MB, available: 10 * MB })
})

test("space check keeps a safety margin of the file size", () => {
  assert.equal(checkSpace({ usage: 0, quota: 25 * MB }, 20 * MB).ok, true)
  assert.equal(checkSpace({ usage: 0, quota: 19 * MB }, 20 * MB).ok, false)
})

test("an unknown estimate does not block an import", () => assert.deepEqual(checkSpace(undefined, 20 * MB), { ok: true }))

test("OPFS is preferred when it works", async () => {
  const opfs = backend("opfs"), idb = backend("idb")
  const files = await createBookFiles({ opfs, idb, estimate: async () => ({ usage: 0, quota: 900 * MB }) })
  assert.equal(files.backend, "opfs")
  await files.write("a", blob(MB))
  assert.equal(opfs.files.size, 1)
  assert.equal(idb.files.size, 0)
})

test("IndexedDB is used when OPFS is missing or fails its probe", async () => {
  const idb = backend("idb")
  assert.equal((await createBookFiles({ opfs: null, idb })).backend, "idb")
  const broken = { ...backend("opfs"), write: async () => { throw new Error("SecurityError") } }
  const files = await createBookFiles({ opfs: broken, idb })
  assert.equal(files.backend, "idb")
  await files.write("a", blob(1))
  assert.equal(idb.files.size, 1)
})

test("a write without room fails with the actionable error and stores nothing", async () => {
  const opfs = backend("opfs")
  const files = await createBookFiles({ opfs, idb: null, estimate: async () => ({ usage: 99 * MB, quota: 100 * MB }) })
  await assert.rejects(() => files.write("big", blob(30 * MB)), error => error instanceof InsufficientSpaceError && error.needed === 30 * MB && error.available === MB)
  assert.equal(opfs.files.has("big"), false)
})

test("persistent storage is requested once, without failing when unsupported", async () => {
  let calls = 0
  await createBookFiles({ opfs: backend("opfs"), idb: null, persist: async () => { calls++; return true } })
  assert.equal(calls, 1)
  await assert.doesNotReject(() => createBookFiles({ opfs: backend("opfs"), idb: null, persist: async () => { throw new Error("no") } }))
})

test("read, remove, list and clear work through the chosen backend", async () => {
  const files = await createBookFiles({ opfs: backend("opfs"), idb: null })
  await files.write("a", blob(1)); await files.write("b", blob(2))
  assert.deepEqual((await files.ids()).sort(), [ "a", "b" ])
  assert.equal((await files.read("b")).size, 2)
  await files.remove("a")
  assert.deepEqual(await files.ids(), [ "b" ])
  await files.clear()
  assert.deepEqual(await files.ids(), [])
})

test("with no usable backend, creating the store fails clearly", async () => {
  await assert.rejects(() => createBookFiles({ opfs: null, idb: null }), /storage/i)
})
