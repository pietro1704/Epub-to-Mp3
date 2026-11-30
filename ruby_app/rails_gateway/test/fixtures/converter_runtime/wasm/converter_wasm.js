// TEST FIXTURE. Hand-written stand-in for the wasm-bindgen glue that
// `wasm-bindgen --target web` generates from crates/converter-wasm. It is not
// generated code and performs no conversion: it keeps the entry-point names
// (default init, tts_catalog_json_v2, inspect_epub) so Rails tests can exercise the
// page's runtime loading without a Rust toolchain. Continuous integration runs
// the same tests against the real generated runtime.

let initialised = false
let readerFixtures

// Like the real glue, initialisation fetches the sibling .wasm by relative URL
// and compiles it by streaming, which requires the application/wasm type.
export default async function init() {
  const response = await fetch(new URL("converter_wasm_bg.wasm", import.meta.url))
  const { instance } = await WebAssembly.instantiateStreaming(response)
  readerFixtures = await (await fetch(new URL("reader_contract.json", import.meta.url))).json()
  initialised = true
  return instance.exports
}

function requireInitialised() {
  if (!initialised) throw new Error("Fixture runtime used before init()")
}

// This deliberately recognises only the checked-in sample's bytes. It is not
// an EPUB parser. CONVERTER_RUNTIME=built exercises Rust inspection in CI;
// the fixture proves browser queue/presentation/transport behaviour locally.
export function inspect_epub(bytes) {
  requireInitialised()
  let checksum = 2166136261
  for (const byte of bytes) checksum = Math.imul(checksum ^ byte, 16777619) >>> 0
  if (bytes.length !== 3204 || checksum !== 3869543550) throw new Error("Invalid EPUB archive")
  return JSON.stringify({ bookTitle: "Test Multi Feature Book", bookAuthor: "Equipe de Testes", chapters: [] })
}

// The golden answer for the Rails tests' synthetic two-page PDF, in the shape the
// Rust export returns; this is not a PDF parser. Any other file is rejected, and
// the app then lists it without chapters.
export function inspect_pdf(bytes) {
  requireInitialised()
  const source = new TextDecoder().decode(bytes)
  const texts = ["Primeira pagina do livro.", "Segunda pagina do livro."]
  if (!texts.every(text => source.includes(`(${text}) Tj`))) throw new Error("Invalid PDF")
  const chapters = texts.map((text, page) => ({ index: String(page + 1), name: `Page ${page + 1}`,
    sourcePath: `page-${page + 1}`, textChars: text.length, text, level: 0 }))
  return JSON.stringify({ bookTitle: "two_pages", bookAuthor: "", language: null, chapters,
    skippedPages: (source.match(/\/Type \/Page\b/g)?.length ?? texts.length) - texts.length })
}

// These reader fixtures are pre-authored golden responses, not a JS reader
// implementation. Unknown source chapters fail instead of using a JS parser,
// sanitizer, paginator or matcher. Real WASM acceptance remains separate.
export function reader_inspect_epub_json_v1(bytes) {
  inspect_epub(bytes)
  return JSON.stringify(readerFixtures.sampleBook)
}

export function reader_chapter_json_v1(json) {
  requireInitialised()
  const request = JSON.parse(json)
  const layouts = readerFixtures.layouts[request.html]
  if (!layouts) throw new Error("No golden reader fixture for this chapter.")
  const query = ["needle", "café", "missing", "chapterOlá"].includes(request.searchText) ? request.searchText : ""
  const audio = request.audioText === "narrated words" ? request.audioText : ""
  return JSON.stringify(layouts[`${query}|${audio}`])
}

export function tts_catalog_json_v2() {
  requireInitialised()
  return JSON.stringify({
    version: 2,
    providers: [
      {
        provider: "piper",
        runtime: "piper",
        revision: "fixture",
        targets: ["web"],
        capabilities: { audio_bytes: true, online: false },
      },
    ],
    models: [
      {
        id: "pt_BR-faber-medium",
        engine: "piper",
        revision: "fixture",
        artifacts: [],
        runtime_available: true,
      },
    ],
  })
}

// Provides only catalog data. The browser still fetches, hashes and publishes
// both fixture artifacts through the application installer and real OPFS.
export function tts_manual_catalog_json_v2() {
  const catalog = JSON.parse(tts_catalog_json_v2())
  const artifacts = [
    {
      name: "model.onnx",
      url: new URL("low-model.data", import.meta.url).href,
      sha256: "38f57715044c22f586404642ff4a6abfbb53adbafc0ffb5a58a734b3c26b0809",
      bytes: 30,
    },
    {
      name: "model.onnx.json",
      url: new URL("low-model.json", import.meta.url).href,
      sha256: "717e0e2be4f8617fd7b4da8c5b13158bb461e7da03b76628e59b60af41d28046",
      bytes: 42,
    },
  ]
  catalog.models.push({
    id: "pt_BR-fixture-low",
    engine: "piper",
    revision: artifacts.map(artifact => artifact.sha256).join(":"),
    artifacts,
    runtime_available: true,
    manual_only: true,
  })
  return JSON.stringify(catalog)
}
