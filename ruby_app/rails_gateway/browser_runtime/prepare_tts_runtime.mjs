// Copies the pinned browser TTS libraries into a directory that becomes the
// tts/ subtree of the generated runtime tree. Nothing is bundled or renamed:
// ONNX Runtime Web and Emscripten locate their siblings by relative URL.
// The eSpeak NG phonemizer is not an npm package: browser_runtime/phonemizer/ holds
// the build of the snapshot vendored for the native clients (scripts/build_web_phonemizer.rb).
import { copyFile, mkdir, readFile, writeFile } from "node:fs/promises"
import { resolve } from "node:path"
import { fileURLToPath } from "node:url"

const INSTALLED_PACKAGES = fileURLToPath(new URL("./node_modules", import.meta.url))
const VENDORED_PHONEMIZER = fileURLToPath(new URL("./phonemizer", import.meta.url))

const COPIED_FILES = {
  // The extern-wasm ES module imports its companion loader from env.wasm.wasmPaths.
  "onnxruntime-web/dist": ["ort.wasm.min.mjs", "ort-wasm-simd-threaded.mjs", "ort-wasm-simd-threaded.wasm"],
}

// Tesseract for scanned PDF pages, published under ocr/. Only the LSTM cores: the pinned
// tessdata_fast models carry no legacy data. Language models are not part of the tree.
const OCR_FILES = {
  "tesseract.js/dist": ["tesseract.esm.min.js", "worker.min.js"],
  "tesseract.js-core": ["tesseract-core-lstm.wasm.js", "tesseract-core-simd-lstm.wasm.js",
    "tesseract-core-relaxedsimd-lstm.wasm.js"],
}

// Emscripten emits the phonemizer as a classic script that only assigns a
// factory variable. A module worker cannot importScripts, so the published
// file gains a default export and is otherwise byte-identical.
const PHONEMIZER = {
  binaries: ["piper_phonemize.wasm", "piper_phonemize.data"],
  script: "piper_phonemize.js",
  factory: "createPiperPhonemize",
}

/**
 * @param {string} destination directory that receives the tts/ files
 * @param {string} [packages] node_modules directory holding the pinned packages
 * @param {string} [phonemizer] directory holding the built eSpeak NG phonemizer
 */
export async function prepareTtsRuntime(destination, packages = INSTALLED_PACKAGES, phonemizer = VENDORED_PHONEMIZER) {
  await mkdir(destination, { recursive: true })
  for (const [directory, names] of Object.entries(COPIED_FILES)) {
    for (const name of names) await copyFile(resolve(packages, directory, name), resolve(destination, name))
  }
  const ocr = resolve(destination, "ocr")
  await mkdir(ocr, { recursive: true })
  for (const [directory, names] of Object.entries(OCR_FILES)) {
    for (const name of names) await copyFile(resolve(packages, directory, name), resolve(ocr, name))
  }
  for (const name of PHONEMIZER.binaries) await copyFile(resolve(phonemizer, name), resolve(destination, name))
  const classicScript = await readFile(resolve(phonemizer, PHONEMIZER.script), "utf8")
  if (!new RegExp(`var ${PHONEMIZER.factory}\\s*=`).test(classicScript))
    throw new Error(`${PHONEMIZER.script} no longer declares ${PHONEMIZER.factory}; review how it is published.`)
  await writeFile(resolve(destination, PHONEMIZER.script), `${classicScript}\nexport default ${PHONEMIZER.factory};\n`)
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const destination = process.argv[2]
  if (!destination) {
    console.error("usage: node prepare_tts_runtime.mjs OUTPUT_DIR")
    process.exit(64)
  }
  await prepareTtsRuntime(resolve(destination))
}
