// Book inspection module worker. Message contract: {version: 1, requestId, kind:
// "epub" | "reader" | "pdf", file} -> {version: 1, requestId, document} or
// {version: 1, requestId, error}. The File crosses by reference; its bytes are
// read and parsed here, so a large book never blocks the page.
import initConverter, * as converter from "../wasm/converter_wasm.js"

const port = /** @type {any} */ (self)

port.onmessage = async (/** @type {MessageEvent} */ { data }) => {
  try {
    if (data.version !== 1) throw new Error("Unsupported inspection contract")
    await initConverter()
    const bytes = new Uint8Array(await data.file.arrayBuffer())
    let json
    if (data.kind === "pdf") json = converter.inspect_pdf(bytes, data.file.name)
    else if (data.kind === "epub") json = converter.inspect_epub(bytes)
    else if (data.kind === "reader") {
      if (typeof converter.reader_inspect_epub_json_v1 !== "function") throw new Error("The embedded runtime does not provide reader_inspect_epub_json_v1.")
      json = converter.reader_inspect_epub_json_v1(bytes)
    } else throw new Error("Unknown inspection kind")
    port.postMessage({ version: 1, requestId: data.requestId, document: JSON.parse(json) })
  } catch (error) {
    port.postMessage({ version: 1, requestId: data.requestId, error: String(error?.message ?? error) })
  }
}
