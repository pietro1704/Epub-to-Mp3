// The shared contract cases of converter-core, through the real converter-wasm
// (see converter_wasm_for_tests.mjs for how to provide it).
import assert from "node:assert/strict"
import { readdirSync, readFileSync } from "node:fs"
import test from "node:test"
import { loadTestWasm, withoutWasm } from "./converter_wasm_for_tests.mjs"
import { chapterWordCount } from "../app/javascript/runtime/chapter_duration.js"

const contracts = new URL("../../../crates/converter-core/tests/contracts/", import.meta.url)

function operations(wasm) {
  return {
    pdfReadingMap: (input) => JSON.parse(wasm.pdf_reading_map_json_v1(JSON.stringify(input))),
    chapterDownloads: (input) => JSON.parse(wasm.chapter_downloads_json_v1(JSON.stringify(input))),
    conversionQueue: (input) => JSON.parse(wasm.conversion_queue_json_v1(JSON.stringify(input))),
    conversionChapterProgress: (input) =>
      JSON.parse(wasm.conversion_chapter_progress_json_v1(JSON.stringify(input))),
    libraryRecentOrder: (input) => JSON.parse(wasm.library_recent_order_json_v1(JSON.stringify(input))),
    playbackResumeRewind: ({ resumes }) => ({
      rewinds: resumes.map((resume) => JSON.parse(wasm.playback_resume_rewind_json_v1(JSON.stringify(resume)))),
    }),
    chapterDurationEstimate: (input) => JSON.parse(wasm.chapter_duration_estimates_json_v1(JSON.stringify(input))),
    chapterWordCount: ({ texts }) => ({
      words: texts.map(({ text, textOffset }) => chapterWordCount(text, textOffset ?? 0)),
    }),
    sentenceTiming: ({ chapters }) => ({
      results: chapters.map((chapter) => JSON.parse(wasm.sentence_timing_json_v1(JSON.stringify(chapter)))),
    }),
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

test("converter-wasm matches every contract case", { skip: withoutWasm }, async () => {
  const run = operations(await loadTestWasm())
  const files = readdirSync(contracts).filter((name) => name.endsWith(".json"))
  assert.ok(files.length > 0)
  for (const name of files) {
    const { operation, input, expected } = JSON.parse(readFileSync(new URL(name, contracts), "utf8"))
    assert.ok(run[operation], `${name}: unbound operation ${operation}`)
    assert.deepEqual(run[operation](input), expected, name)
  }
})
