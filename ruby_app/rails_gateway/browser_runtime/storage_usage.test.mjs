import assert from "node:assert/strict"
import test from "node:test"
import { DEFAULT_BUDGET_BYTES, formatBytes, storageSummary } from "../app/javascript/runtime/storage_usage.js"

// WEB-SETTINGS-STORAGE (iPhone settings.storageUsage/Total/Footer): used space against a 2 GB budget.
const GB = 1024 ** 3
test("the default budget is 2 GB", () => assert.equal(DEFAULT_BUDGET_BYTES, 2 * GB))

test("the bar is used over budget", () => {
  const summary = storageSummary({ usage: GB / 2 })
  assert.deepEqual(summary, { used: GB / 2, budget: 2 * GB, fraction: 0.25, full: false })
})

test("a full or exceeded budget is flagged and the bar is capped", () => {
  assert.deepEqual(storageSummary({ usage: 3 * GB }), { used: 3 * GB, budget: 2 * GB, fraction: 1, full: true })
})

test("the browser quota lowers the budget when it is smaller", () => {
  assert.equal(storageSummary({ usage: 10, quota: 100 }).budget, 100)
  assert.equal(storageSummary({ usage: 10, quota: 50 * GB }).budget, 2 * GB)
})

test("an unavailable estimate reads as nothing used", () => {
  assert.deepEqual(storageSummary(undefined), { used: 0, budget: 2 * GB, fraction: 0, full: false })
  assert.equal(storageSummary({ usage: Number.NaN }).used, 0)
})

test("sizes read in the largest fitting unit", () => {
  assert.equal(formatBytes(0), "0 B")
  assert.equal(formatBytes(1536), "1.5 KB")
  assert.equal(formatBytes(5 * 1024 ** 2), "5 MB")
  assert.equal(formatBytes(1.25 * GB), "1.25 GB")
})
