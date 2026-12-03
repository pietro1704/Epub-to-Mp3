import test from "node:test"
import assert from "node:assert/strict"
import { createDownloadMeter, describeProgress } from "../app/javascript/runtime/download_progress.js"
import { installArtifacts } from "../app/javascript/runtime/model_installation.js"

test("the meter smooths speed over samples at least 250 ms apart and derives the ETA (same rule as converter-core)", () => {
  const total = 10_000_003
  const meter = createDownloadMeter(total, 0)
  let progress = meter.record(1_000_000, 1000)
  assert.equal(progress.bytesPerSecond, 1_000_000)
  assert.ok(Math.abs(progress.etaSeconds - (total - 1_000_000) / 1_000_000) < 1e-9)
  assert.equal(meter.record(1_100_000, 1100).bytesPerSecond, 1_000_000)
  progress = meter.record(4_000_000, 3000)
  const expected = 0.5 * 1_500_000 + 0.5 * 1_000_000
  assert.equal(progress.bytesPerSecond, expected)
  assert.ok(Math.abs(progress.etaSeconds - (total - 4_000_000) / expected) < 1e-9)
  assert.equal(progress.fraction, 4_000_000 / total)
})

test("no speed or ETA before the first sample, and the text falls back to the percentage", () => {
  const progress = createDownloadMeter(100, 0).record(5, 100)
  assert.equal(progress.bytesPerSecond, null)
  assert.equal(progress.etaSeconds, null)
  assert.equal(describeProgress(progress, { progress: "{percent}% · {speed}/s · {eta} left", measuring: "{percent}%" }), "5%")
})

test("the text shows percentage, speed and time left", () => {
  const text = describeProgress({ fraction: 0.4, bytesPerSecond: 2_000_000, etaSeconds: 75 },
    { progress: "{percent}% · {speed}/s · {eta} left", measuring: "{percent}%" })
  assert.equal(text, "40% · 2.0 MB/s · 1m 15s left")
})

test("installArtifacts streams each body and reports cumulative progress to the end", async () => {
  const model = { id: "v", artifacts: [] }
  const bodies = new Map()
  for (const name of [ "a.onnx", "b.json" ]) {
    const bytes = new TextEncoder().encode(name.repeat(50))
    const sha256 = Buffer.from(await crypto.subtle.digest("SHA-256", bytes)).toString("hex")
    model.artifacts.push({ name, url: "https://m.example/" + name, bytes: bytes.length, sha256 })
    bodies.set("https://m.example/" + name, bytes)
  }
  const files = new Map()
  const directory = {
    async getFileHandle(name, o = {}) {
      if (!files.has(name) && !o.create) throw new DOMException("x", "NotFoundError")
      if (!files.has(name)) files.set(name, new Blob())
      return { getFile: async () => files.get(name), createWritable: async () => { let p; return { write: async b => { p = b }, close: async () => files.set(name, p), abort: async () => {} } } }
    },
    async removeEntry(name) { if (!files.delete(name)) throw new DOMException("x", "NotFoundError") },
  }
  const download = async url => {
    const bytes = bodies.get(url)
    return new Response(new ReadableStream({ start(c) { c.enqueue(bytes.slice(0, 10)); c.enqueue(bytes.slice(10)); c.close() } }),
      { headers: { "content-length": String(bytes.length) } })
  }
  let tick = 0
  const seen = []
  await installArtifacts(model, directory, download, { onProgress: p => seen.push(p), now: () => (tick += 500) })
  assert.ok(seen.length >= 4)
  assert.deepEqual(seen.map(p => p.fraction), [...seen.map(p => p.fraction)].sort((a, b) => a - b))
  assert.equal(seen.at(-1).fraction, 1)
  assert.ok(seen.some(p => p.bytesPerSecond > 0 && p.etaSeconds >= 0))
})
