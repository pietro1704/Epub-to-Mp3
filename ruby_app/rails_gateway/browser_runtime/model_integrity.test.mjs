import test from "node:test"
import assert from "node:assert/strict"
import { ModelIntegrity } from "runtime/model_integrity"

test("with no model ever installed, the error says to install it", async () => {
  const integrity = new ModelIntegrity({ openDirectory: async () => { throw new DOMException("A requested file or directory could not be found", "NotFoundError") } })
  await assert.rejects(integrity.verifyFaber(), /Install the model before converting/)
})
