// An explicit install stages and verifies every artifact before changing a model's public names.
// Copies of the original files remain readable during rollback (OPFS File snapshots do not).
import { browserArtifacts, browserSelections } from "runtime/tts_catalog"
import { loadTtsCatalog } from "runtime/converter_runtime"
import { createDownloadMeter } from "runtime/download_progress"

async function openModels(create) {
  if (!navigator.storage?.getDirectory) throw new DOMException("Origin-private file system unavailable", "NotSupportedError")
  const root = await navigator.storage.getDirectory()
  return root.getDirectoryHandle("piper", { create })
}

async function read(directory, name) {
  try { return await (await directory.getFileHandle(name)).getFile() }
  catch (error) {
    if (error.name !== "NotFoundError") throw error
    return null
  }
}

async function write(directory, name, blob) {
  const handle = await directory.getFileHandle(name, { create: true })
  const writer = await handle.createWritable()
  try { await writer.write(blob); await writer.close() }
  catch (error) { await writer.abort().catch(() => {}); throw error }
}

/** Checks a stored Blob or freshly received bytes against the catalog size and digest. */
async function matches(body, artifact) {
  if (!body) return false
  const isBlob = body instanceof Blob
  if ((isBlob ? body.size : body.byteLength) !== artifact.bytes) return false
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", isBlob ? await body.arrayBuffer() : body))
  return Array.from(digest, byte => byte.toString(16).padStart(2, "0")).join("") === artifact.sha256
}

async function remove(directory, name) {
  try { await directory.removeEntry(name) }
  catch (error) { if (error.name !== "NotFoundError") throw error }
}

export async function installedModel(model, directory) {
  try { directory ??= await openModels(false) }
  catch (error) { if (error.name === "NotFoundError") return false; throw error }
  for (const artifact of browserArtifacts(model)) {
    if (!await matches(await read(directory, artifact.name), artifact)) return false
  }
  return true
}

/**
 * Reads a body chunk by chunk so the page can show progress, straight into one buffer of the
 * catalog size: the same bytes are hashed and written, with no Blob copy to read back. A body
 * longer than the catalog size returns null, which fails the checksum.
 */
async function receive(response, bytes, onChunk) {
  if (!response.body?.getReader) {
    const body = new Uint8Array(await response.arrayBuffer())
    onChunk(body.byteLength)
    return body
  }
  const reader = response.body.getReader()
  const buffer = new Uint8Array(Number.isSafeInteger(bytes) && bytes > 0 ? bytes : 0)
  let length = 0
  for (;;) {
    const { done, value } = await reader.read()
    if (done) break
    onChunk(value.byteLength)
    if (length + value.byteLength > buffer.length) {
      await reader.cancel().catch(() => {})
      return null
    }
    buffer.set(value, length)
    length += value.byteLength
  }
  return length === buffer.length ? buffer : buffer.subarray(0, length)
}

export async function installArtifacts(model, directory, download = fetch, { onProgress, now = () => performance.now() } = {}) {
  if (await installedModel(model, directory)) return
  const artifacts = browserArtifacts(model)
  const meter = createDownloadMeter(artifacts.reduce((sum, artifact) => sum + artifact.bytes, 0), now())
  let loaded = 0
  const prefix = ".install-" + crypto.randomUUID()
  const stage = name => prefix + "-new-" + name
  const backup = name => prefix + "-old-" + name
  const previous = new Set()
  const touched = []
  let rollbackComplete = true
  try {
    for (const artifact of artifacts) {
      const response = await download(artifact.url)
      if (!response.ok) throw new Error("Model download failed: HTTP " + response.status)
      const body = await receive(response, artifact.bytes, size => { loaded += size; onProgress?.(meter.record(loaded, now())) })
      if (!await matches(body, artifact)) throw new Error("Model checksum validation failed: " + artifact.name)
      await write(directory, stage(artifact.name), body)
      const old = await read(directory, artifact.name)
      if (old) {
        await write(directory, backup(artifact.name), old)
        previous.add(artifact.name)
      }
    }
    for (const { name } of artifacts) {
      touched.push(name)
      await write(directory, name, await read(directory, stage(name)))
    }
    if (!await installedModel(model, directory)) throw new Error("Installed model verification failed.")
  } catch (error) {
    for (const name of touched) {
      try {
        if (previous.has(name)) await write(directory, name, await read(directory, backup(name)))
        else await remove(directory, name)
      } catch { rollbackComplete = false }
    }
    if (!rollbackComplete) throw new Error("Model installation failed. Retained previous artifacts: " + prefix, { cause: error })
    throw error
  } finally {
    for (const { name } of artifacts) {
      await remove(directory, stage(name))
      if (rollbackComplete) await remove(directory, backup(name))
    }
  }
}

export async function removeArtifacts(model, directory) {
  for (const { name } of browserArtifacts(model)) await remove(directory, name)
}

/** Tells the page that a model started or finished installing, or was removed. */
const announce = () => globalThis.document?.dispatchEvent(new Event("model-installation:changed"))

/** Shares the install lock, so a removal never interleaves with a download. */
export function removeModel(model) {
  return navigator.locks.request("ebook-tts:install-model", async () => removeArtifacts(model, await openModels(true)))
    .finally(announce)
}

let active
/** Whether any model is installing now: background installs yield to the user's own. */
export const modelInstallationActive = () => active !== undefined
export const pendingModelInstallation = modelId => active?.modelId === modelId ? active?.promise : undefined

export function installModel(modelId, onProgress) {
  if (active) {
    if (active.modelId === modelId) return active.promise
    return Promise.reject(new Error("Another model installation is active."))
  }
  const install = async () => {
    const catalog = await loadTtsCatalog(true)
    if (!browserSelections(catalog).some(selection => selection.model_id === modelId)) {
      throw new Error("No compatible browser runtime for the selected model.")
    }
    const model = catalog.models.find(candidate => candidate.id === modelId)
    await installArtifacts(model, await openModels(true), fetch, { onProgress })
  }
  const promise = navigator.locks.request("ebook-tts:install-model", install).finally(() => { active = undefined; announce() })
  active = { modelId, promise }
  announce()
  return promise
}
