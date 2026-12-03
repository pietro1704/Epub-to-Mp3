// License gate for the browser runtime's npm dependencies (licensing plan L11).
// Run with: node --test --test-concurrency=2 browser_runtime/
import assert from "node:assert/strict"
import { readFile } from "node:fs/promises"
import { test } from "node:test"

const ALLOWED = new Set(["MIT", "ISC", "BSD-2-Clause", "BSD-3-Clause", "Apache-2.0", "0BSD", "CC0-1.0"])

// @diffusionstudio/piper-wasm declares MIT for its packaging, but its compiled
// piper_phonemize.wasm/.data is eSpeak NG (GPL-3.0-or-later). That is a known,
// documented exception: public/licenses carries the GPL text and the source offer.
const DECLARED_MIT_CONTAINING_GPL = "node_modules/@diffusionstudio/piper-wasm"

const lock = JSON.parse(await readFile(new URL("./package-lock.json", import.meta.url), "utf8"))
const packages = Object.entries(lock.packages).filter(([path]) => path !== "")

test("every locked npm package declares an allowed permissive license", () => {
  const rejected = packages
    .filter(([, entry]) => !ALLOWED.has(entry.license))
    .map(([path, entry]) => `${path}: ${entry.license ?? "no license field"}`)
  assert.deepEqual(rejected, [])
})

test("the eSpeak NG phonemizer exception still matches a locked package", () => {
  // Its notices are asserted by test/integration/licenses_test.rb.
  assert.ok(lock.packages[DECLARED_MIT_CONTAINING_GPL], "the exception no longer matches a locked package")
})
