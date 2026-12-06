// The shared contract cases of converter-core, through the real converter-wasm.
// Build it with bin/build-runtime-wasm and point TTS_TEST_WASM_DIR at the output,
// or run with CONVERTER_RUNTIME=built after bin/build-runtime (as CI does).
import assert from "node:assert/strict"
import { readdirSync, readFileSync } from "node:fs"
import { join, resolve } from "node:path"
import test from "node:test"
import { fileURLToPath, pathToFileURL } from "node:url"

function builtRuntimeWasm() {
  if (process.env.CONVERTER_RUNTIME !== "built") return undefined
  const gateway = new URL("../", import.meta.url)
  const { runtime_id: runtimeId } = JSON.parse(readFileSync(new URL("config/runtime_manifest.json", gateway), "utf8"))
  return fileURLToPath(new URL(`public/runtime/${runtimeId}/wasm/`, gateway))
}

const directory = process.env.TTS_TEST_WASM_DIR || builtRuntimeWasm()
const contracts = new URL("../../../crates/converter-core/tests/contracts/", import.meta.url)

function operations(wasm) {
  return {
    pdfReadingMap: (input) => JSON.parse(wasm.pdf_reading_map_json_v1(JSON.stringify(input))),
    chapterDownloads: (input) => JSON.parse(wasm.chapter_downloads_json_v1(JSON.stringify(input))),
    conversionQueue: (input) => JSON.parse(wasm.conversion_queue_json_v1(JSON.stringify(input))),
    libraryRecentOrder: (input) => JSON.parse(wasm.library_recent_order_json_v1(JSON.stringify(input))),
    playbackClock: ({ times }) => ({
      seconds: times.map((time) => wasm.playback_clock_seconds_v1(time.audioSeconds, time.speed)),
    }),
    followPairing: ({ steps }) => {
      const pairing = new wasm.FollowPairing()
      const turns = []
      for (const step of steps) {
        if (step.type === "manualTurn") pairing.suspend_after_manual_turn()
        else if (step.type === "resume") pairing.resume()
        else if (step.type === "narrated") turns.push(pairing.target_page(step.shown, step.narrated, step.follow) ?? null)
        else assert.fail(`unknown follow step ${step.type}`)
      }
      return { turns }
    },
  }
}

test("converter-wasm matches every contract case", { skip: !directory && "Provide a built converter-wasm directory" }, async () => {
  const wasm = await import(pathToFileURL(resolve(directory, "converter_wasm.js")))
  await wasm.default({ module_or_path: readFileSync(join(directory, "converter_wasm_bg.wasm")) })
  const run = operations(wasm)
  const files = readdirSync(contracts).filter((name) => name.endsWith(".json"))
  assert.ok(files.length > 0)
  for (const name of files) {
    const { operation, input, expected } = JSON.parse(readFileSync(new URL(name, contracts), "utf8"))
    assert.ok(run[operation], `${name}: unbound operation ${operation}`)
    assert.deepEqual(run[operation](input), expected, name)
  }
})
