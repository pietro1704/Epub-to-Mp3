import test from "node:test"
import assert from "node:assert/strict"
import { ListenStarter } from "../app/javascript/runtime/listen_start.js"

// WEB-LISTEN-NO-CONVERSION-SILENT: as on iPhone, asking to listen starts the conversion at that point.
function setup(state = {}) {
  const calls = { converted: [], heard: [] }
  const workspace = { draining: false, state: { phase: "idle", queue: [], queuePaused: false, ...state } }
  const starter = new ListenStarter({ workspace,
    convert: bookId => { calls.converted.push(bookId); workspace.draining = true; return true },
    listen: detail => calls.heard.push(detail) })
  return { starter, workspace, calls }
}
const request = { bookId: "a", chapterIndex: 2, textOffset: 9 }

test("with no conversion, listening starts one and begins at the requested point once its job exists", () => {
  const { starter, workspace, calls } = setup()
  assert.equal(starter.request(request), "convert")
  assert.deepEqual(calls.converted, [ "a" ])
  starter.observe(workspace.state)
  assert.deepEqual(calls.heard, [])
  starter.observe({ activeBookId: "a", activeJobId: "job-1" })
  starter.observe({ activeBookId: "a", activeJobId: "job-1" })
  assert.deepEqual(calls.heard, [ request ])
})

test("a finished conversion of another book is not played; the new book converts first", () => {
  const old = { phase: "finished", activeBookId: "b", activeJobId: "job-b" }
  const { starter, calls } = setup(old)
  assert.equal(starter.request(request), "convert")
  starter.observe(old)
  assert.deepEqual(calls.heard, [])
})

test("a second request while the conversion starts replaces the first without converting again", () => {
  const { starter, calls } = setup()
  starter.request(request)
  assert.equal(starter.request({ ...request, textOffset: 30 }), "convert")
  starter.observe({ activeBookId: "a", activeJobId: "job-1" })
  assert.deepEqual(calls.converted, [ "a" ])
  assert.equal(calls.heard[0].textOffset, 30)
})

test("this book's running or finished conversion plays at once", () => {
  for (const phase of [ "converting", "finished" ]) {
    const { starter, calls } = setup({ phase, activeBookId: "a", activeJobId: "job-1" })
    assert.equal(starter.request(request), "play")
    assert.deepEqual([ calls.heard, calls.converted ], [ [ request ], [] ])
  }
})

test("this book's failed or cancelled conversion starts again", () => {
  for (const phase of [ "failed", "cancelled" ]) {
    const { starter, calls } = setup({ phase, activeBookId: "a", activeJobId: "job-1" })
    assert.equal(starter.request(request), "convert")
    assert.deepEqual(calls.converted, [ "a" ])
  }
})

test("another book converting or a paused batch is reported, never silent", () => {
  for (const state of [ { phase: "converting", activeBookId: "b", activeJobId: "job-b" }, { queuePaused: true } ]) {
    const { starter, calls } = setup(state)
    assert.equal(starter.request(request), "busy")
    assert.deepEqual([ calls.heard, calls.converted ], [ [], [] ])
  }
})
