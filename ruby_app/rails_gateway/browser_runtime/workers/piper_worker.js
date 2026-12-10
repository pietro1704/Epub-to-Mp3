// Piper module worker, version 2 message contract (shared with the React
// worker and rt:piper_client): {version, requestId, text, modelId,
// modelRevision?, voice?} -> {version, requestId, modelId, format: "mp3",
// audio, receipt} or {version, requestId, error}. Rust encodes the MP3.
import initConverter, * as converter from "../wasm/converter_wasm.js"
import { PiperRuntime } from "./piper_runtime.js"
import { createRequestQueue } from "./request_queue.js"

/** @type {{key: string, runtime: PiperRuntime} | undefined} */
let prepared
const port = /** @type {any} */ (self)

// One synthesis at a time; {version: 2, cancel: requestId} skips a queued
// segment or drops the reply of the running one. The prepared voice survives.
const queue = createRequestQueue(handle)

port.onmessage = (/** @type {MessageEvent} */ { data }) => {
  if (data.version === 2 && data.cancel !== undefined) queue.cancel(data.cancel)
  else queue.push(data)
}

async function handle(/** @type {any} */ data, /** @type {() => boolean} */ isCancelled) {
  try {
    if (data.version !== 2) throw new Error("Unsupported synthesis contract")
    await initConverter()
    const key = JSON.stringify([ data.modelId, data.modelRevision ])
    if (prepared?.key !== key) {
      if (typeof converter.synthesis_onnx_threads_v1 !== "function") throw new Error("The embedded converter does not support the synthesis profile")
      // Rust's one performance profile: every core once the page is cross-origin isolated.
      const threads = converter.synthesis_onnx_threads_v1(navigator.hardwareConcurrency || 1, self.crossOriginIsolated === true)
      const previous = prepared
      prepared = { key, runtime: await PiperRuntime.prepare(data.modelId, data.modelRevision, threads) }
      await previous?.runtime.dispose()
    }
    if (typeof converter.piper_phonemizer_text_v1 !== "function") throw new Error("The embedded converter does not support phonemizer text")
    if (typeof converter.piper_lead_space_ids_json_v1 !== "function") throw new Error("The embedded converter does not support the lead space")
    const audio = await prepared.runtime.synthesize(data.text, data.voice, converter.piper_phonemizer_text_v1, converter.piper_lead_space_ids_json_v1)
    if (typeof converter.encode_pcm_f32_mp3 !== "function") throw new Error("The embedded converter does not support float PCM")
    const mp3 = converter.encode_pcm_f32_mp3(audio.samples, audio.sampleRate)
    if (!(mp3 instanceof Uint8Array)) throw new Error("The embedded converter returned invalid MP3")
    if (isCancelled()) return
    // wasm-bindgen already copied the Vec<u8> out of wasm memory: transfer that buffer as is.
    const owned = mp3.buffer instanceof ArrayBuffer && mp3.byteOffset === 0 && mp3.byteLength === mp3.buffer.byteLength
    const encoded = owned ? mp3.buffer : mp3.slice().buffer
    const marks = sentenceMarks(audio.marksRequest)
    port.postMessage({
      version: 2, requestId: data.requestId, modelId: data.modelId, format: "mp3", audio: encoded, marks,
      receipt: { runtime: "piper-web", modelRevision: audio.modelRevision, voice: audio.voice },
    }, [ encoded ])
  } catch (error) {
    if (!isCancelled()) port.postMessage({ version: 2, requestId: data.requestId, error: String(error) })
  }
}

/** Marks never cost the audio: without them the whole segment is highlighted. */
function sentenceMarks(/** @type {string | undefined} */ request) {
  try {
    const marks = request ? JSON.parse(/** @type {any} */ (converter).piper_sentence_marks_json_v1(request)) : []
    return marks.length ? marks : undefined
  } catch {
    return undefined
  }
}
