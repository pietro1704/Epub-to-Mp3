// The real converter-wasm for node tests. Build it with bin/build-runtime-wasm and point
// TTS_TEST_WASM_DIR at the output, or run with CONVERTER_RUNTIME=built after bin/build-runtime
// (as CI does). Without either, tests that need converter-core skip.
import { readFileSync } from "node:fs"
import { join, resolve } from "node:path"
import { fileURLToPath, pathToFileURL } from "node:url"

function builtRuntimeWasm() {
  if (process.env.CONVERTER_RUNTIME !== "built") return undefined
  const gateway = new URL("../", import.meta.url)
  const { runtime_id: runtimeId } = JSON.parse(readFileSync(new URL("config/runtime_manifest.json", gateway), "utf8"))
  return fileURLToPath(new URL(`public/runtime/${runtimeId}/wasm/`, gateway))
}

export const wasmDirectory = process.env.TTS_TEST_WASM_DIR || builtRuntimeWasm()
export const withoutWasm = !wasmDirectory && "Provide a built converter-wasm directory"

let loaded
/** The initialised converter-wasm module, loaded once. */
export function loadTestWasm() {
  loaded ??= (async () => {
    const wasm = await import(pathToFileURL(resolve(wasmDirectory, "converter_wasm.js")))
    await wasm.default({ module_or_path: readFileSync(join(wasmDirectory, "converter_wasm_bg.wasm")) })
    return wasm
  })()
  return loaded
}
