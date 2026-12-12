import assert from "node:assert/strict"
import test from "node:test"
import { runFirstLaunchVoices } from "../app/javascript/runtime/first_launch_voices.js"

const plan = models => request => JSON.stringify({ schema_version: 1, models, request: JSON.parse(request) })
const faber = { language: "pt", model_id: "pt_BR-faber-medium", download_bytes: 1, licence_id: "CC0-1.0" }
const memory = () => { const data = {}; return { getItem: k => data[k] ?? null, setItem: (k, v) => { data[k] = v } } }

test("the Rust plan decides the voice; each voice installs once per browser", async () => {
  const storage = memory(), installed = [], requests = []
  const options = {
    plan: request => { requests.push(JSON.parse(request)); return plan([ faber ])(request) },
    install: async id => { installed.push(id) },
    installedIds: [], languages: [ "pt-BR", "en" ], storage,
  }
  assert.deepEqual(await runFirstLaunchVoices(options), [ "pt_BR-faber-medium" ])
  assert.deepEqual(await runFirstLaunchVoices(options), [])
  assert.deepEqual(installed, [ "pt_BR-faber-medium" ])
  assert.deepEqual(requests[0], { schema_version: 1, device_languages: [ "pt-BR", "en" ], installed_model_ids: [], platform: "Linux" })
})

test("a failed download is retried at the next launch", async () => {
  const storage = memory()
  const base = { plan: plan([ faber ]), installedIds: [], languages: [ "pt-BR" ], storage }
  assert.deepEqual(await runFirstLaunchVoices({ ...base, install: async () => { throw new Error("offline") } }), [])
  assert.deepEqual(await runFirstLaunchVoices({ ...base, install: async () => {} }), [ "pt_BR-faber-medium" ])
})

test("a runtime without the plan, or a plan that throws, installs nothing", async () => {
  const base = { install: async () => assert.fail("must not install"), installedIds: [], languages: [ "pt" ], storage: memory() }
  assert.deepEqual(await runFirstLaunchVoices({ ...base, plan: undefined }), [])
  assert.deepEqual(await runFirstLaunchVoices({ ...base, plan: () => { throw new Error("bad") } }), [])
})

test("a voice whose install throws because an explicit install is active is not remembered", async () => {
  const storage = memory()
  const base = { plan: plan([ faber ]), installedIds: [], languages: [ "pt-BR" ], storage }
  assert.deepEqual(await runFirstLaunchVoices({ ...base, install: async () => { throw new Error("Another model installation is active.") } }), [])
  assert.equal(storage.getItem("ebook-tts:first-launch-voices:v1"), null)
})
