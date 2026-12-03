// Verifies installed model files against the checksums of the Rust catalog
// before inference. Port of the former React client's BrowserModelIntegrity.ts (removed in the Rails cutover). The
// OPFS directory and the digest are injected so the policy is testable.

import { browserArtifacts } from "runtime/tts_catalog"

/**
 * @typedef {import("./converter_runtime.js").TtsCatalogModel} TtsCatalogModel
 * @typedef {{name: string, sha256: string, bytes: number}} ExpectedArtifact
 * @typedef {object} ArtifactDirectory
 * @property {(name: string) => Promise<{getFile(): Promise<File>}>} getFileHandle
 * @property {(name: string) => Promise<void>} removeEntry
 * @typedef {(data: ArrayBuffer) => Promise<ArrayBuffer>} Digest
 */

export const FABER_ARTIFACTS = Object.freeze([
  Object.freeze({ name: "pt_BR-faber-medium.onnx", sha256: "75e913eb463db0b6ac7ddf68d3e4c9ac19ace36dc3b710a81039b448352b8ffc", bytes: 63_221_984 }),
  Object.freeze({ name: "pt_BR-faber-medium.onnx.json", sha256: "6b6801319e5a70aa4d75c63343515f55d1cd671ecd1ac511586bc16216812261", bytes: 6_257 }),
])

/** @type {Digest} */
const sha256 = (data) => crypto.subtle.digest("SHA-256", data)

/** @returns {Promise<ArtifactDirectory>} */
async function piperDirectory() {
  return (await navigator.storage.getDirectory()).getDirectoryHandle("piper")
}

export class ModelIntegrity {
  /**
   * @param {{openDirectory?: () => Promise<ArtifactDirectory>, digest?: Digest}} [io]
   */
  constructor({ openDirectory = piperDirectory, digest = sha256 } = {}) {
    this.openDirectory = openDirectory
    this.digest = digest
    /** File identities already hashed in this page, so weights are not re-read per segment. @type {Map<string, string>} */
    this.verified = new Map()
  }

  /**
   * The Faber pair; corrupt files are removed so the next install starts clean.
   * @param {ArtifactDirectory} [directory]
   */
  verifyFaber(directory) {
    return this.verify(FABER_ARTIFACTS, "Faber medium", directory, true)
  }

  /**
   * Any catalog model; corrupt files stay until the user reinstalls explicitly.
   * @param {TtsCatalogModel} model
   * @param {ArtifactDirectory} [directory]
   */
  verifyModel(model, directory) {
    return this.verify(browserArtifacts(model), model.id, directory, false)
  }

  invalidate() { this.verified.clear() }

  /**
   * @param {readonly ExpectedArtifact[]} expected
   * @param {string} label
   * @param {ArtifactDirectory | undefined} directory
   * @param {boolean} removeCorrupt
   */
  async verify(expected, label, directory, removeCorrupt) {
    /** @type {ArtifactDirectory | undefined} */
    let artifacts = directory
    for (const artifact of expected) {
      /** @type {File} */
      let file
      try {
        // The folder itself is missing until the first model is installed.
        artifacts ??= await this.openDirectory()
        file = await (await artifacts.getFileHandle(artifact.name)).getFile()
      } catch {
        throw new Error(`${label} is incomplete. Install the model before converting.`)
      }
      const identity = `${artifact.sha256}:${file.size}:${file.lastModified}`
      if (this.verified.get(artifact.name) === identity) continue
      const digest = await this.digest(await file.arrayBuffer())
      const hash = Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, "0")).join("")
      if (file.size !== artifact.bytes || hash !== artifact.sha256) {
        this.verified.clear()
        for (const corrupted of removeCorrupt ? expected : []) {
          try { await artifacts?.removeEntry(corrupted.name) } catch { /* Preserve unrelated models. */ }
        }
        throw new Error(`${label} checksum validation failed. ${removeCorrupt
          ? "Corrupt model files were removed; reinstall the model."
          : "Reinstall the model explicitly."}`)
      }
      this.verified.set(artifact.name, identity)
    }
  }
}
