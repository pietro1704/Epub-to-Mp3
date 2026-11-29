import assert from "node:assert/strict"
import { createHash } from "node:crypto"
import test from "node:test"
import { OCR_MODELS, installOcrModel, installedOcrModel, ocrModelFor } from "../app/javascript/runtime/ocr_models.js"

/** The slice of an origin-private directory the installer uses. */
function memoryDirectory(files = new Map()) {
  const missing = () => new DOMException("missing", "NotFoundError")
  return {
    files,
    async getFileHandle(name, { create = false } = {}) {
      if (!create && !files.has(name)) throw missing()
      return {
        getFile: async () => files.get(name),
        createWritable: async () => {
          let pending
          return { write: async (blob) => { pending = blob }, close: async () => { files.set(name, pending) }, abort: async () => {} }
        },
      }
    },
  }
}

const body = "synthetic model bytes"
const model = {
  language: "por", file: "por.traineddata", url: "https://models.invalid/por.traineddata",
  bytes: body.length, sha256: createHash("sha256").update(body).digest("hex"),
}

test("each OCR language is pinned to one commit, size and hash", () => {
  for (const language of [ "por", "eng", "spa" ]) {
    const entry = OCR_MODELS[language]
    assert.match(entry?.url ?? "", /^https:\/\/raw\.githubusercontent\.com\/tesseract-ocr\/tessdata_fast\/[0-9a-f]{40}\//)
    assert.match(entry.sha256, /^[0-9a-f]{64}$/)
    assert.ok(entry.bytes > 1_000_000)
  }
})

test("the book language picks the OCR model", () => {
  assert.equal(ocrModelFor("pt-BR")?.language, "por")
  assert.equal(ocrModelFor("EN_us")?.language, "eng")
  assert.equal(ocrModelFor("es")?.language, "spa")
  assert.equal(ocrModelFor("ja"), null)
  assert.equal(ocrModelFor(""), null)
})

test("asking whether a model is installed downloads nothing", async () => {
  const directory = memoryDirectory()
  assert.equal(await installedOcrModel(model, directory), false)
  assert.equal(directory.files.size, 0)
})

test("an installed model is verified, kept and not downloaded again", async () => {
  const directory = memoryDirectory()
  let downloads = 0
  const download = async () => { downloads++; return new Response(body) }
  await installOcrModel(model, directory, download)
  assert.equal(await installedOcrModel(model, directory), true)
  await installOcrModel(model, directory, download)
  assert.equal(downloads, 1)
})

test("a download that fails the hash or the request stores nothing", async () => {
  const directory = memoryDirectory()
  await assert.rejects(installOcrModel(model, directory, async () => new Response("x".repeat(body.length))), /checksum/)
  await assert.rejects(installOcrModel(model, directory, async () => new Response("", { status: 404 })), /HTTP 404/)
  assert.equal(directory.files.size, 0)
})
