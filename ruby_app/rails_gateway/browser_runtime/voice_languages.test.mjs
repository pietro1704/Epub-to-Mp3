import test from "node:test"
import assert from "node:assert/strict"
import * as catalogView from "../app/javascript/runtime/tts_catalog.js"

test("voices are grouped by base language, as in the iPhone Models screen", () => {
  const models = [
    { id: "pt_BR-faber-medium", languages: [ "pt-BR" ] },
    { id: "en_US-amy-medium", languages: [ "en-US" ] },
    { id: "pt_PT-tugao-medium", languages: [ "pt-PT" ] },
  ]
  const selections = [ ...models.map(({ id }) => ({ engine: "piper", model_id: id })), { engine: "system", model_id: null } ]
  const groups = catalogView.groupByLanguage?.(selections, models)
  assert.deepEqual(groups?.map(group => [ group.language, group.selections.map(s => s.model_id) ]), [
    [ "pt", [ "pt_BR-faber-medium", "pt_PT-tugao-medium" ] ],
    [ "en", [ "en_US-amy-medium" ] ],
    [ null, [ null ] ],
  ])
})
