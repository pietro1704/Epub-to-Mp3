import { loadTestWasm, withoutWasm } from "./converter_wasm_for_tests.mjs"
import * as fixture from "../test/fixtures/converter_runtime/wasm/converter_wasm.js"

const wasm = withoutWasm ? fixture : await loadTestWasm()
export const reduceQueue = wasm.conversion_queue_json_v1
