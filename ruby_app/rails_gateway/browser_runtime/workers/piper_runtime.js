// One immutable ONNX session over installed model bytes. Port of
// the former React client's BrowserPiperRuntime.ts (removed in the Rails cutover). ONNX Runtime Web and the
// phonemizer are imported as native ES modules from the sibling tts/ subtree
// (ADR R-02); it never fetches weights: models come only from OPFS piper/.
import { env, InferenceSession, Tensor } from "../tts/ort.wasm.min.mjs"
import createPiperPhonemize from "../tts/piper_phonemize.js"
import { createPhonemizerSession } from "./phonemizer_session.js"
import { assertInstalledModelId, assertSegmentLength, modelRevision, speakerFor, validatedConfig, validatedPhonemeIds, withDurationOutput } from "./piper_model.js"

const TTS_BASE = new URL("../tts/", import.meta.url).href

/** @param {string} modelId */
async function readInstalled(modelId) {
  const directory = await (await navigator.storage.getDirectory()).getDirectoryHandle("piper")
  // getFileHandle without { create: true } only opens files that exist.
  const read = async (/** @type {string} */ name) => (await (await directory.getFileHandle(name)).getFile()).arrayBuffer()
  return { model: await read(`${modelId}.onnx`), config: await read(`${modelId}.onnx.json`) }
}

export class PiperRuntime {
  /**
   * @param {InferenceSession} session
   * @param {import("./piper_model.js").PiperConfig} config
   * @param {string} modelRevision
   */
  constructor(session, config, modelRevision) {
    this.session = session
    this.config = config
    this.modelRevision = modelRevision
    // One phonemizer module per loaded voice, reused by every segment.
    this.phonemizer = createPhonemizerSession(async (sink) => createPiperPhonemize({
      print: (/** @type {string} */ message) => { ({ phoneme_ids: sink.ids, phonemes: sink.phonemes } = JSON.parse(message)) },
      printErr: (/** @type {string} */ message) => { sink.error = message },
      locateFile: (/** @type {string} */ name) => `${TTS_BASE}${name.split("/").pop()}`,
    }))
  }

  /**
   * @param {string} modelId
   * @param {string} [expectedRevision] refuses a model replaced since capture
   * @param {number} [threads] ONNX Runtime Web threads from the Rust synthesis profile
   */
  static async prepare(modelId, expectedRevision, threads = 1) {
    assertInstalledModelId(modelId)
    const installed = await readInstalled(modelId)
    const revision = await modelRevision(installed.model, installed.config)
    if (expectedRevision && expectedRevision !== revision) throw new Error("Installed model revision changed before preparation")
    const config = validatedConfig(JSON.parse(new TextDecoder().decode(installed.config)))
    env.wasm.numThreads = Math.max(1, Math.floor(threads))
    env.wasm.wasmPaths = TTS_BASE
    const load = (/** @type {Uint8Array} */ bytes) => InferenceSession.create(bytes, { executionProviders: [ "wasm" ] })
    const patched = withDurationOutput(installed.model)
    // Sentence marks are optional: a voice that refuses the extra output loads as installed.
    const session = (patched && await load(patched).catch(() => null)) || await load(new Uint8Array(installed.model))
    return new PiperRuntime(session, config, revision)
  }

  /**
   * @param {string} text
   * @param {string} [requestedVoice]
   * @param {(text: string, espeakVoice: string) => string} [phonemizerText] rewrites the text the
   *   phonemizer reads (the shared Rust rules); the marks still match the original text
   * @param {(idsJson: string, phonemeIdMapJson: string) => string} [leadSpaceIds] puts the shared
   *   lead space first in every sentence (native piper-rs does the same)
   * @returns {Promise<{samples: Float32Array, sampleRate: number, modelRevision: string, voice: string, marksRequest?: string}>}
   */
  async synthesize(text, requestedVoice, phonemizerText = (/** @type {string} */ original) => original, leadSpaceIds = (/** @type {string} */ ids) => ids) {
    assertSegmentLength(text)
    const { ids: phonemeIds, phonemes, error: phonemeError } = await this.phonemizer.phonemize([ "-l", this.config.espeak.voice, "--input", JSON.stringify([ { text: phonemizerText(text, this.config.espeak.voice) } ]), "--espeak_data", "/espeak-ng-data" ])
    const ids = validatedPhonemeIds(JSON.parse(leadSpaceIds(JSON.stringify(validatedPhonemeIds(phonemeIds, phonemeError)), JSON.stringify(this.config.phoneme_id_map ?? {}))), phonemeError)
    const { speaker, voice } = speakerFor(this.config, requestedVoice)
    const { noise_scale, length_scale, noise_w } = this.config.inference
    /** @type {Record<string, Tensor>} */
    const feeds = {
      input: new Tensor("int64", BigInt64Array.from(ids, BigInt), [ 1, ids.length ]),
      input_lengths: new Tensor("int64", BigInt64Array.from([ BigInt(ids.length) ]), [ 1 ]),
      scales: new Tensor("float32", new Float32Array([ noise_scale, length_scale, noise_w ]), [ 3 ]),
    }
    if (this.session.inputNames.includes("sid")) feeds.sid = new Tensor("int64", BigInt64Array.from([ BigInt(speaker) ]), [ 1 ])
    else if (requestedVoice !== undefined) throw new Error("This model does not accept a speaker selection")
    const results = await this.session.run(feeds)
    const output = results.output?.data
    const durations = results["/Ceil_output_0"]?.data
    if (!(output instanceof Float32Array)) throw new Error("Piper returned an unsupported audio tensor")
    const sampleRate = this.config.audio.sample_rate
    // Rust matches these against the text (piper_sentence_marks_json_v1).
    const marksRequest = durations instanceof Float32Array
      ? JSON.stringify({ text, phonemes, phonemeIds: ids, phonemeIdMap: this.config.phoneme_id_map, durations: Array.from(durations), samples: output.length, sampleRate })
      : undefined
    return { samples: output, sampleRate, modelRevision: this.modelRevision, voice, marksRequest }
  }

  dispose() {
    this.phonemizer.reset()
    return this.session.release()
  }
}
