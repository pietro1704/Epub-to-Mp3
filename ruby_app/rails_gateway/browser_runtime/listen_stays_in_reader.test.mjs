import { reduceQueue } from "./conversion_queue_for_tests.mjs"
import test from "node:test"
import assert from "node:assert/strict"
import { ConversionWorkspace } from "../app/javascript/runtime/conversion_workspace.js"

// As on iPhone, a conversion started by asking to listen keeps the listener in the reader.
const client = {
  submit: async () => ({ jobId: "job-1" }),
  poll: async (_job, { onSnapshot }) => { const done = { state: "finished", progressPercent: 100 }; onSnapshot(done); return done },
}

test("a conversion started for listening does not leave the current tab", async () => {
  const workspace = new ConversionWorkspace({ reduceQueue, client })
  const tabs = []
  workspace.subscribe(state => tabs.push(state.tab))
  await workspace.submit([ { document: { bookTitle: "A", chapters: [] }, keepTab: true } ])
  assert.deepEqual([ ...new Set(tabs) ], [ "setup" ])
  assert.equal(workspace.state.canViewDownloads, true)
})
