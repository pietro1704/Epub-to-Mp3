// Browser OCR for scanned PDF pages: pdf.js draws a page and the pinned Tesseract
// worker, served with the runtime, reads it. Nothing leaves the browser.
import { installOcrModel, installedOcrModel, ocrModelBytes, ocrModelFor } from "runtime/ocr_models"
import { loadConverterRuntime, runtimeBaseUrl } from "runtime/converter_runtime"

/** About 216 dpi: enough for body text without very large canvases. */
const SCALE = 3
const LSTM_ONLY = 1

// WASM feature probes, as in wasm-feature-detect: each module validates only with the feature.
const SIMD = [ 0,97,115,109,1,0,0,0,1,5,1,96,0,1,123,3,2,1,0,10,10,1,8,0,65,0,253,15,253,98,11 ]
const RELAXED_SIMD = [ 0,97,115,109,1,0,0,0,1,5,1,96,0,1,123,3,2,1,0,10,15,1,13,0,65,1,253,15,65,2,253,15,253,128,2,11 ]

export function ocrCoreFile(validate = (bytes) => WebAssembly.validate(new Uint8Array(bytes))) {
  const flavour = validate(RELAXED_SIMD) ? "relaxedsimd-" : validate(SIMD) ? "simd-" : ""
  return `tesseract-core-${flavour}lstm.wasm.js`
}

/**
 * Speaks the protocol of tesseract.js 7.0.0's worker directly: its createWorker cannot
 * take language data already held by the page and would otherwise fetch it from a CDN.
 */
export async function startOcrWorker(worker, { corePath, language, data }) {
  const pending = new Map()
  let jobs = 0, failure = null
  const fail = (error) => {
    failure = error
    for (const job of pending.values()) job.reject(error)
    pending.clear()
  }
  worker.onerror = (event) => fail(new Error(event.message || "The OCR engine could not start."))
  worker.onmessage = ({ data: message }) => {
    const job = pending.get(message.jobId)
    if (!job || message.status === "progress") return
    pending.delete(message.jobId)
    if (message.status === "resolve") job.resolve(message.data)
    else job.reject(new Error(String(message.data)))
  }
  const send = (action, payload) => new Promise((resolve, reject) => {
    if (failure) return reject(failure)
    const jobId = `job-${++jobs}`
    pending.set(jobId, { resolve, reject })
    worker.postMessage({ workerId: "ocr", jobId, action, payload })
  })
  try {
    await send("load", { options: { lstmOnly: true, corePath, logging: false } })
    await send("loadLanguage", { langs: [ { code: language, data } ], options: { cacheMethod: "none", gzip: false, lstmOnly: true } })
    await send("initialize", { langs: language, oem: LSTM_ONLY, config: {} })
  } catch (error) {
    worker.terminate()
    throw error
  }
  return {
    recognize: async (image) => (await send("recognize", { image, options: {}, output: { text: true } })).text,
    terminate: () => worker.terminate(),
  }
}

async function openReader(model, file, pdfWorkerSrc) {
  const base = new URL("tts/ocr/", runtimeBaseUrl())
  const data = await ocrModelBytes(model)
  const pdfjs = await import("pdfjs")
  pdfjs.GlobalWorkerOptions.workerSrc = pdfWorkerSrc
  const task = pdfjs.getDocument({ data: new Uint8Array(await file.arrayBuffer()) })
  let engine
  try {
    const pdf = await task.promise
    engine = await startOcrWorker(new Worker(new URL("worker.min.js", base)),
      { corePath: new URL(ocrCoreFile(), base).href, language: model.language, data })
    return {
      read: async (number) => {
        const page = await pdf.getPage(number)
        const viewport = page.getViewport({ scale: SCALE })
        const canvas = document.createElement("canvas")
        canvas.width = Math.floor(viewport.width)
        canvas.height = Math.floor(viewport.height)
        await page.render({ canvas, viewport }).promise
        const image = await new Promise((resolve, reject) => canvas.toBlob(
          (blob) => blob ? resolve(blob) : reject(new Error("The page could not be drawn for OCR.")), "image/png"))
        return engine.recognize(new Uint8Array(await image.arrayBuffer()))
      },
      close: async () => { engine.terminate(); await task.destroy() },
    }
  } catch (error) {
    await task.destroy()
    throw error
  }
}

/** What ReaderSession needs to read a scanned PDF. */
export function browserOcr({ pdfWorkerSrc, fallbackLanguage }) {
  const parsed = async (file, call) => {
    const runtime = await loadConverterRuntime()
    return JSON.parse(call(runtime, new Uint8Array(await file.arrayBuffer())))
  }
  return {
    scannedPages: (file) => parsed(file, (runtime, bytes) => runtime.pdf_image_pages(bytes, file.name)),
    modelFor: (language) => ocrModelFor(language) ?? ocrModelFor(fallbackLanguage()) ?? ocrModelFor("pt"),
    installed: (model) => installedOcrModel(model),
    install: (model) => installOcrModel(model),
    open: (model, file) => openReader(model, file, pdfWorkerSrc()),
    inspect: (file, pages) => parsed(file, (runtime, bytes) =>
      runtime.inspect_pdf_with_ocr(bytes, file.name, JSON.stringify({ pages }))),
  }
}
