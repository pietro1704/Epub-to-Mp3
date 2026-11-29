// Tesseract language models for scanned PDF pages. Nothing here downloads on its own:
// installOcrModel runs only from an explicit user action.
const SOURCE = "https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/87416418657359cb625c412a48b6e1d6d41c29bd/"

const entry = (language, bytes, sha256) =>
  ({ language, file: `${language}.traineddata`, url: `${SOURCE}${language}.traineddata`, bytes, sha256 })

export const OCR_MODELS = {
  por: entry("por", 1982756, "c4932b937207a9514b7514d518b931a99938c02a28a5a5a553f8599ed58b7deb"),
  eng: entry("eng", 4113088, "7d4322bd2a7749724879683fc3912cb542f19906c83bcc1a52132556427170b2"),
  spa: entry("spa", 2294433, "6f2e04d02774a18f01bed44b1111f2cd7f3ba7ac9dc4373cd3f898a40ea6b464"),
}

const BASE_LANGUAGES = { pt: "por", en: "eng", es: "spa" }

/** The model for a book language such as `pt-BR`, or null when none is offered. */
export function ocrModelFor(language) {
  return OCR_MODELS[BASE_LANGUAGES[String(language ?? "").toLowerCase().split(/[-_]/)[0]]] ?? null
}

async function matches(blob, model) {
  if (blob.size !== model.bytes) return false
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", await blob.arrayBuffer()))
  return Array.from(digest, (byte) => byte.toString(16).padStart(2, "0")).join("") === model.sha256
}

async function openDirectory() {
  const root = await navigator.storage.getDirectory()
  return root.getDirectoryHandle("ocr", { create: true })
}

export async function installedOcrModel(model, directory) {
  directory ??= await openDirectory()
  try { return await matches(await (await directory.getFileHandle(model.file)).getFile(), model) }
  catch (error) {
    if (error.name === "NotFoundError") return false
    throw error
  }
}

/** The stored bytes of an installed model. */
export async function ocrModelBytes(model, directory) {
  directory ??= await openDirectory()
  return new Uint8Array(await (await (await directory.getFileHandle(model.file)).getFile()).arrayBuffer())
}

/** Downloads, verifies and only then stores the model; an installed one is kept. */
export async function installOcrModel(model, directory, download = fetch) {
  directory ??= await openDirectory()
  if (await installedOcrModel(model, directory)) return
  const response = await download(model.url)
  if (!response.ok) throw new Error("OCR model download failed: HTTP " + response.status)
  const blob = await response.blob()
  if (!await matches(blob, model)) throw new Error("OCR model checksum validation failed: " + model.file)
  const writer = await (await directory.getFileHandle(model.file, { create: true })).createWritable()
  try { await writer.write(blob); await writer.close() }
  catch (error) { await writer.abort().catch(() => {}); throw error }
}
