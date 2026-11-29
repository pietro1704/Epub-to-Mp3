import test from "node:test"
import assert from "node:assert/strict"
import { browserDownloadSelections, installedManualBrowserSelections, listedBrowserSelections } from "../app/javascript/runtime/tts_catalog.js"

const model = (id, extra) => ({ id, engine: "piper", revision: "r", runtime_available: true, artifacts: [ {} ], ...extra })
const catalog = {
  providers: [ { provider: "piper", runtime: "piper", targets: [ "web" ], capabilities: { audio_bytes: true, online: false } } ],
  models: [ model("pt_BR-faber-medium", { hidden: false }), model("ru_RU-denis-medium", { hidden: true }) ],
}
const ids = selections => selections.map(selection => selection.model_id)

test("a hidden voice is offered only after it is installed, as on the iPhone", async () => {
  assert.deepEqual(ids(listedBrowserSelections(catalog)), [ "pt_BR-faber-medium" ])
  assert.deepEqual(ids(browserDownloadSelections(catalog)), [ "pt_BR-faber-medium" ])
  assert.deepEqual(ids(await installedManualBrowserSelections(catalog, async () => true)), [ "ru_RU-denis-medium" ])
  assert.deepEqual(ids(await installedManualBrowserSelections(catalog, async () => false)), [])
})
