import test from "node:test"
import assert from "node:assert/strict"
import { convertReadiness } from "runtime/convert_readiness"

const piper = model_id => ({ engine: "piper", model_id, voice: null })
const system = { engine: "system", model_id: null, voice: null }
const catalog = { models: [ { id: "faber", engine: "piper" }, { id: "amy", engine: "piper" } ] }
const readiness = (preferences, { installed = [], installing } = {}) => convertReadiness(preferences, {
  catalog, installed: async model => installed.includes(model.id),
  pendingInstallation: id => id === installing ? Promise.resolve() : undefined,
})

test("a missing Piper voice blocks conversion and names the model to install", async () => {
  assert.deepEqual(await readiness([ { primary: piper("faber"), secondary: system } ]), { state: "missing", modelId: "faber" })
})

test("a voice that is being installed is reported as preparing", async () => {
  assert.deepEqual(await readiness([ { primary: piper("faber"), secondary: null } ], { installing: "faber" }),
    { state: "preparing", modelId: "faber" })
})

test("conversion is ready once every book has an installed Piper voice", async () => {
  const books = [ { primary: piper("faber"), secondary: null }, { primary: piper("amy"), secondary: null } ]
  assert.deepEqual(await readiness(books, { installed: [ "faber" ] }), { state: "missing", modelId: "amy" })
  assert.deepEqual(await readiness(books, { installed: [ "faber", "amy" ] }), { state: "ready" })
})

test("an installed Piper secondary can carry the job", async () => {
  assert.deepEqual(await readiness([ { primary: piper("faber"), secondary: piper("amy") } ], { installed: [ "amy" ] }), { state: "ready" })
})

test("a voice that needs no local model is left to the converter", async () => {
  assert.deepEqual(await readiness([ { primary: system, secondary: null } ]), { state: "ready" })
})
