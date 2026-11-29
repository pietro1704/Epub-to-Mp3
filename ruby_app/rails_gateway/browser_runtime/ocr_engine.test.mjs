import assert from "node:assert/strict"
import test from "node:test"
import { ocrCoreFile, startOcrWorker } from "../app/javascript/runtime/ocr_engine.js"

function fakeWorker({ reject = null } = {}) {
  const worker = {
    sent: [], terminated: false,
    postMessage(message) {
      worker.sent.push(message)
      const failed = message.action === reject
      queueMicrotask(() => worker.onmessage({ data: { jobId: message.jobId,
        status: failed ? "reject" : "resolve", data: failed ? "synthetic" : { text: "lido" } } }))
    },
    terminate() { worker.terminated = true },
  }
  return worker
}

test("the OCR worker gets the installed language bytes and is never given a download source", async () => {
  const worker = fakeWorker()
  const data = new Uint8Array([ 1, 2 ])
  const engine = await startOcrWorker(worker, { corePath: "/runtime/core.js", language: "por", data })
  assert.equal((await engine.recognize(new Uint8Array())).text, "lido")
  assert.deepEqual(worker.sent.map((message) => message.action), [ "load", "loadLanguage", "initialize", "recognize" ])
  assert.deepEqual(worker.sent[1].payload.langs, [ { code: "por", data } ])
  assert.equal(worker.sent[1].payload.options.cacheMethod, "none")
  assert.equal(worker.sent[1].payload.options.langPath, undefined)
  assert.equal(worker.sent[2].payload.langs, "por")
  engine.terminate()
  assert.equal(worker.terminated, true)
})

test("an engine that cannot start is terminated and reports why", async () => {
  const worker = fakeWorker({ reject: "initialize" })
  await assert.rejects(startOcrWorker(worker, { corePath: "c", language: "por", data: new Uint8Array() }), /synthetic/)
  assert.equal(worker.terminated, true)
})

test("the core matches what the browser's WASM supports", () => {
  assert.equal(ocrCoreFile(() => true), "tesseract-core-relaxedsimd-lstm.wasm.js")
  assert.equal(ocrCoreFile(() => false), "tesseract-core-lstm.wasm.js")
  // The real probes must be valid modules on a SIMD-capable engine.
  assert.notEqual(ocrCoreFile(), "tesseract-core-lstm.wasm.js")
})
