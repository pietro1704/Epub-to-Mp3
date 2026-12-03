// The web phonemizer must hand a Piper 1.5 voice the same phonemes the native clients do.
// Piper 1.5 voices were trained with eSpeak NG snapshot 724808c, which native uses; the web
// wasm is built from that same vendored snapshot (scripts/build_web_phonemizer.rb).
// native_reference.json holds the output of a native build of that snapshot.
// Run with: node --test --test-concurrency=2 browser_runtime/
import assert from "node:assert/strict"
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises"
import { createRequire } from "node:module"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { pathToFileURL } from "node:url"
import { test } from "node:test"
import { prepareTtsRuntime } from "./prepare_tts_runtime.mjs"

const reference = JSON.parse(await readFile(new URL("./phonemizer/native_reference.json", import.meta.url), "utf8"))

async function loadPhonemizer(t) {
  const root = await mkdtemp(join(tmpdir(), "phonemizer-parity-"))
  t.after(() => rm(root, { recursive: true, force: true }))
  await prepareTtsRuntime(root)
  // Node treats .js outside a package as CommonJS; a module worker does not.
  await writeFile(join(root, "piper_phonemize.mjs"), await readFile(join(root, "piper_phonemize.js")))
  // The browser build fetches its siblings; serve them from disk.
  const nodeFetch = globalThis.fetch
  globalThis.fetch = async (url) => {
    const path = new URL(url, pathToFileURL(`${root}/`)).pathname
    if (!path.startsWith(root)) return nodeFetch(url)
    const type = path.endsWith(".wasm") ? "application/wasm" : "application/octet-stream"
    return new Response(await readFile(path), { headers: { "content-type": type } })
  }
  t.after(() => { globalThis.fetch = nodeFetch })
  // A Node-aware Emscripten build reads its siblings with fs instead of fetching them.
  globalThis.require ??= createRequire(import.meta.url)
  globalThis.__dirname = root
  const { default: create } = await import(pathToFileURL(join(root, "piper_phonemize.mjs")).href)
  return (voice, text) => new Promise(async (resolve, reject) => {
    let result
    const module = await create({
      locateFile: (name) => join(root, name),
      print: (line) => { result = JSON.parse(line) },
      printErr: () => {},
    })
    try {
      module.callMain(["-l", voice, "--input", JSON.stringify([{ text }]), "--espeak_data", "/espeak-ng-data"])
      resolve(result.phonemes.join(""))
    } catch (error) { reject(error) }
  })
}

test("the web phonemizer matches native eSpeak NG 724808c for every reference sample", async (t) => {
  const phonemize = await loadPhonemizer(t)
  for (const sample of reference.samples) {
    assert.ok(sample.phonemes, `no native reference for ${sample.text}`)
    assert.equal(await phonemize(sample.voice, sample.text), sample.phonemes, `${sample.voice}: ${sample.text}`)
  }
})

test("the Brazilian diphthongs in pai, lei, seis and mau are covered and come out as native writes them", async (t) => {
  const phonemize = await loadPhonemizer(t)
  for (const word of ["pai", "lei", "seis", "mau"]) {
    const sample = reference.samples.find((entry) => entry.voice === "pt-br" && entry.text === word)
    assert.ok(sample?.phonemes, `no native reference for ${word}`)
    assert.equal(await phonemize("pt-br", word), sample.phonemes, word)
  }
})

// piper_phonemizer_text_v1 (crates/converter-wasm/src/piper_text.rs) rewrites the text with the
// native rules before this phonemizer reads it. These are its outputs for invented sentences.
const sentenceEnds = (phonemes) => phonemes.split(".").length - 1

test("a title whose stop the shared text rules removed does not end the sentence", async (t) => {
  const phonemize = await loadPhonemizer(t)
  const title = await phonemize("pt-br", "Ontem, Dr Pedro chegou.")
  assert.equal(sentenceEnds(title), 1, title)
  const article = await phonemize("pt-br", "Ontem, Art. Pedro chegou.")
  assert.equal(sentenceEnds(article), 1, article)
  assert.ok(article.includes("ˌaɾtʃˈiɡʊ"), `the stop kept the abbreviation entry: ${article}`)
  // Unrewritten, the stop after the title is a sentence end of its own.
  assert.equal(sentenceEnds(await phonemize("pt-br", "Ontem, Dr. Pedro chegou.")), 2)
})

test("a blanked divider and a clock time in words are not spelled out", async (t) => {
  const phonemize = await loadPhonemizer(t)
  const divider = await phonemize("pt-br", "Ele saiu.\n\nElla voltou.")
  assert.ok(!divider.includes("ɪsk"), `no asterisk spelled: ${divider}`)
  const clock = await phonemize("pt-br", "Saiu às 10 horas e 30.")
  assert.ok(!clock.includes("ɡˈa"), `the letter h is not spelled: ${clock}`)
})
