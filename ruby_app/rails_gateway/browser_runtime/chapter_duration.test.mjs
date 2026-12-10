import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import test from "node:test"
import {
  effectiveChapterDuration,
  estimateChapterDuration,
  updateMediaSessionPosition,
  wasmChapterDurationEstimates,
} from "../app/javascript/runtime/chapter_duration.js"
import { loadTestWasm, withoutWasm } from "./converter_wasm_for_tests.mjs"

test("web sends converter-core its own chapter duration contract case", { skip: withoutWasm }, async () => {
  const estimateDurations = wasmChapterDurationEstimates(await loadTestWasm())
  const contract = JSON.parse(
    readFileSync(new URL("../../../crates/converter-core/tests/contracts/chapter_duration_estimate.json", import.meta.url), "utf8"),
  )
  assert.deepEqual(estimateDurations(contract.input.chapters), contract.expected)
})

test("estimate requests carry word counts, never the chapter text", () => {
  const requests = []
  const wasm = {
    chapter_duration_estimates_json_v1: json => {
      requests.push(json)
      return JSON.stringify({ seconds: [ 1 ], byIndex: {} })
    },
  }
  const estimateDurations = wasmChapterDurationEstimates(wasm)
  const marker = "palavrasintetica"
  estimateDurations([ { index: 0, text: Array(5000).fill(marker).join(" ") } ])
  estimateDurations([ { index: 1, text: "one two three four", textOffset: 8 } ])
  assert.equal(requests.length, 2)
  for (const request of requests) {
    assert.ok(!request.includes(marker))
    assert.ok(request.length < 128, request)
    assert.equal(JSON.parse(request).chapters[0].text, undefined)
  }
  assert.equal(JSON.parse(requests[0]).chapters[0].words, 5000)
  assert.equal(JSON.parse(requests[1]).chapters[0].words, 2)
})

test("pre-synthesis estimate uses converter-core and feeds MediaSession position state", () => {
  const estimateDurations = chapters => ({
    seconds: chapters.map(entry => {
      if (entry.text) return entry.text.trim().split(/\s+/).length / 200 * 60
      return (entry.chars ?? 0) / 15
    }),
    byIndex: {},
  })

  const chapterText = Array(300).fill("word").join(" ")
  const estimated = estimateChapterDuration({ index: 0, text: chapterText }, { estimateDurations })
  assert.equal(estimated, 90)

  const pending = effectiveChapterDuration({
    chapter: { index: 0, status: "pending", chars: 1500 },
    sourceChapter: { text: chapterText },
    estimateDurations,
  })
  assert.deepEqual(pending, { seconds: 90, estimated: true })

  const streaming = effectiveChapterDuration({
    chapter: { index: 0, status: "running" },
    chunks: [ { index: 0, durationSeconds: 12 } ],
    sourceChapter: { text: chapterText },
    estimateDurations,
  })
  assert.deepEqual(streaming, { seconds: 90, estimated: true })

  const completed = effectiveChapterDuration({
    chapter: { index: 0, status: "completed" },
    chunks: [ { index: 0, durationSeconds: 40 }, { index: 1, durationSeconds: 45 } ],
    sourceChapter: { text: chapterText },
    estimateDurations,
  })
  assert.deepEqual(completed, { seconds: 85, estimated: false })

  const calls = []
  const mediaSession = { setPositionState: state => calls.push(state) }
  updateMediaSessionPosition(mediaSession, { duration: pending.seconds, position: 15, playbackRate: 1.25 })
  assert.deepEqual(calls, [ { duration: 90, playbackRate: 1.25, position: 15 } ])
})

test("without converter runtime pre-synthesis estimate is zero and MediaSession is untouched", () => {
  assert.equal(estimateChapterDuration({ text: "hello world" }), 0)
  let called = false
  updateMediaSessionPosition({ setPositionState: () => { called = true } }, { duration: 0, position: 0 })
  assert.equal(called, false)
})
