// Run with: node --test --test-concurrency=2 browser_runtime/
import assert from "node:assert/strict"
import { mkdir, mkdtemp, readdir, readFile, rm, writeFile } from "node:fs/promises"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { pathToFileURL } from "node:url"
import { test } from "node:test"
import { prepareTtsRuntime } from "./prepare_tts_runtime.mjs"

// The worker picks one LSTM core by the browser's SIMD support; the wasm is inside the script.
const OCR_CORES = ["tesseract-core-lstm.wasm.js", "tesseract-core-relaxedsimd-lstm.wasm.js", "tesseract-core-simd-lstm.wasm.js"]
const CLASSIC_PHONEMIZER = "var createPiperPhonemize = (() => (options) => ({ options }))();\n"

async function builtPhonemizer(directory, script = CLASSIC_PHONEMIZER) {
  await mkdir(directory, { recursive: true })
  for (const name of ["piper_phonemize.wasm", "piper_phonemize.data"]) await writeFile(join(directory, name), `piper ${name}`)
  await writeFile(join(directory, "piper_phonemize.js"), script)
  return directory
}

async function installedPackages(root) {
  const onnx = join(root, "onnxruntime-web/dist")
  await mkdir(onnx, { recursive: true })
  for (const name of ["ort.wasm.min.mjs", "ort-wasm-simd-threaded.mjs", "ort-wasm-simd-threaded.wasm", "ort.all.min.mjs"])
    await writeFile(join(onnx, name), `onnx ${name}`)
  const tesseract = join(root, "tesseract.js/dist")
  const core = join(root, "tesseract.js-core")
  await mkdir(tesseract, { recursive: true })
  await mkdir(core, { recursive: true })
  for (const name of ["tesseract.esm.min.js", "worker.min.js", "tesseract.min.js"])
    await writeFile(join(tesseract, name), `ocr ${name}`)
  for (const name of [...OCR_CORES, "tesseract-core.wasm.js"]) await writeFile(join(core, name), `core ${name}`)
}

async function workspace(t) {
  const root = await mkdtemp(join(tmpdir(), "prepare-tts-runtime-"))
  t.after(() => rm(root, { recursive: true, force: true }))
  return { packages: join(root, "node_modules"), phonemizer: join(root, "phonemizer"), destination: join(root, "out/tts") }
}

test("copies exactly the files the worker loads, with their original names", async (t) => {
  const { packages, phonemizer, destination } = await workspace(t)
  await installedPackages(packages)
  await builtPhonemizer(phonemizer)

  await prepareTtsRuntime(destination, packages, phonemizer)

  assert.deepEqual((await readdir(destination)).sort(), [
    "ocr",
    "ort-wasm-simd-threaded.mjs",
    "ort-wasm-simd-threaded.wasm",
    "ort.wasm.min.mjs",
    "piper_phonemize.data",
    "piper_phonemize.js",
    "piper_phonemize.wasm",
  ])
  assert.equal(await readFile(join(destination, "ort-wasm-simd-threaded.wasm"), "utf8"), "onnx ort-wasm-simd-threaded.wasm")
})

test("copies the OCR engine the page and its worker load, and no language data", async (t) => {
  const { packages, phonemizer, destination } = await workspace(t)
  await installedPackages(packages)
  await builtPhonemizer(phonemizer)

  await prepareTtsRuntime(destination, packages, phonemizer)

  assert.deepEqual((await readdir(join(destination, "ocr"))).sort(),
    [...OCR_CORES, "tesseract.esm.min.js", "worker.min.js"].sort())
})

test("publishes the classic phonemizer script as an importable ES module", async (t) => {
  const { packages, phonemizer, destination } = await workspace(t)
  await installedPackages(packages)
  await builtPhonemizer(phonemizer)

  await prepareTtsRuntime(destination, packages, phonemizer)

  // Node treats .js outside a package as CommonJS; a module worker does not.
  const published = await readFile(join(destination, "piper_phonemize.js"), "utf8")
  await writeFile(join(destination, "piper_phonemize.mjs"), published)
  const module = await import(pathToFileURL(join(destination, "piper_phonemize.mjs")).href)
  assert.deepEqual(module.default({ locateFile: "kept" }), { options: { locateFile: "kept" } })
  assert.ok(published.startsWith(CLASSIC_PHONEMIZER))
})

test("stops when an upgrade changes how the phonemizer declares its factory", async (t) => {
  const { packages, phonemizer, destination } = await workspace(t)
  await installedPackages(packages)
  await builtPhonemizer(phonemizer, "export default function createPiperPhonemize() {}\n")

  await assert.rejects(prepareTtsRuntime(destination, packages, phonemizer), /no longer declares createPiperPhonemize/)
})

test("stops when a pinned file is missing", async (t) => {
  const { packages, phonemizer, destination } = await workspace(t)
  await installedPackages(packages)
  await builtPhonemizer(phonemizer)
  await rm(join(packages, "onnxruntime-web/dist/ort.wasm.min.mjs"))

  await assert.rejects(prepareTtsRuntime(destination, packages, phonemizer), { code: "ENOENT" })
})
