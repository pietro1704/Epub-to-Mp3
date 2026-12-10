// Seals stored chapter audio against the exact source text, selection,
// synthesis receipts and bytes, using the Rust cache-identity schema. Port of
// the former React client's BrowserAudioIdentity.ts (removed in the Rails cutover).
// New audio is sealed over the per-chapter digests of its book (scheme 2); jobs sealed
// by the former client or before scheme 2 keep verifying through legacyAudioSeals, whose
// format must stay byte-for-byte identical.

/**
 * @typedef {object} AudioReceipt
 * @property {2} version
 * @property {string} session_id
 * @property {number} source_index
 * @property {number} segment_index
 * @property {{encoding: string}} format
 * @property {{selection: object, runtime_revision: string, artifacts: object, reusable: boolean}} identity
 */
/** @typedef {{sourceOffset: number, audioStart: number}} SentenceMark a later sentence start: code points in the segment text, seconds into its audio */
/**
 * @typedef {object} AudioRange
 * @property {number} index
 * @property {string} [text]
 * @property {number} [durationSeconds]
 * @property {SentenceMark[]} [marks]
 * @property {number} byteOffset
 * @property {number} byteLength
 */
/**
 * @typedef {object} StoredAudio
 * @property {number} chapterIndex
 * @property {string} name
 * @property {Blob} blob
 * @property {number} [textOffset]
 * @property {AudioRange[]} [chunks]
 * @property {string} [cacheIdentity] IndexedDB v1 integrity seal written by the former React client
 * @property {string} [synthesisCacheIdentity] seal under the producing Rust synthesis profile
 * @property {2} [identityScheme] 2: sealed over chapter digests and stored with the blob size; absent: sealed over the whole serialized document and the blob hashed again on every restore
 * @property {number} [blobBytes] size of the blob when it was sealed (scheme 2)
 * @property {AudioReceipt[]} [ttsReceipts]
 */
/**
 * @typedef {object} AudioSource
 * @property {object} document
 * @property {{primary: {session?: object}, secondary?: {session?: object} | null}} preferences
 * @property {string} language
 */
/**
 * tts_request_cache_material_v2 from converter-wasm.
 * @typedef {(source: string, language: string, preferences: string, receipts: string) => string} CacheMaterial
 */

/** @param {ArrayBuffer | Uint8Array} value */
async function digest(value) {
  const hash = new Uint8Array(await crypto.subtle.digest("SHA-256", value))
  return Array.from(hash, (byte) => byte.toString(16).padStart(2, "0")).join("")
}

const encoder = new TextEncoder()
/** @param {string} text */
const digestText = (text) => digest(encoder.encode(text))

/**
 * Digests of a document, computed once per document object (a document is never edited
 * in place): the metadata around the chapters and each chapter by its index.
 * @type {WeakMap<object, Promise<{metadata: string, chapters: Map<number, string>}>>}
 */
const documentDigests = new WeakMap()

/** @param {any} document */
function digestsOf(document) {
  let digests = documentDigests.get(document)
  if (!digests) {
    const { chapters = [], ...metadata } = document
    digests = (async () => ({
      metadata: await digestText(JSON.stringify(metadata)),
      chapters: new Map(await Promise.all(chapters.map(async (/** @type {any} */ chapter, /** @type {number} */ position) =>
        /** @type {[number, string]} */ ([ chapter.index ?? position, await digestText(JSON.stringify(chapter)) ])))),
    }))()
    documentDigests.set(document, digests)
  }
  return digests
}

/** @param {AudioSource} source @param {StoredAudio} audio */
async function chapterSource(source, audio) {
  const digests = await digestsOf(source.document)
  const chapter = digests.chapters.get(audio.chapterIndex)
  if (!chapter) throw new Error("Audio has no source chapter")
  return JSON.stringify([ "chapter-digest-v1", digests.metadata, chapter, audio.chapterIndex, audio.textOffset ?? 0, audio.chunks ?? null ])
}

/** @param {AudioSource} source @param {StoredAudio} audio */
function wholeDocumentSource(source, audio) {
  return JSON.stringify([ source.document, audio.chapterIndex, audio.textOffset ?? 0, audio.chunks ?? null ])
}

/**
 * @param {StoredAudio} audio
 * @param {string} serializedSource
 * @param {AudioSource} source
 * @param {CacheMaterial} cacheMaterial
 * @returns {Promise<{profileHash: string, storageHash: string}>}
 */
async function materialHashes(audio, serializedSource, source, cacheMaterial) {
  const receipts = audio.ttsReceipts ?? []
  const conflicting = receipts.some((receipt, index) =>
    receipt.version !== 2 ||
    receipt.format.encoding !== "mp3" ||
    !receipt.session_id ||
    !receipt.identity.reusable ||
    receipt.source_index !== audio.chapterIndex ||
    (index > 0 && receipt.segment_index !== receipts[index - 1].segment_index + 1))
  if (conflicting) throw new Error("Audio has an opaque or conflicting source identity")
  if (new Set(receipts.map((receipt) => receipt.session_id)).size !== 1)
    throw new Error("Audio mixes retired synthesis sessions")
  const material = cacheMaterial(
    serializedSource,
    source.language,
    JSON.stringify(source.preferences),
    JSON.stringify(receipts.map((receipt) => JSON.stringify(receipt))),
  )
  // IndexedDB v1 shipped with [2, "text-v1", source, language, preferences, receipts].
  // Rust #1040 added a digital-silence profile between the text schema and the source to
  // invalidate synthesis cache hits. Keep that profile for reuse, and preserve every
  // original serialized byte after the header for readers of the older storage format.
  const storageMaterial = material.replace(/^\[2,"text-v1","digital-silence-[a-zA-Z0-9.-]+",/, '[2,"text-v1",')
  const profileHash = await digestText(material)
  return { profileHash, storageHash: material === storageMaterial ? profileHash : await digestText(storageMaterial) }
}

/** @param {StoredAudio} audio */
const blobDigest = async (audio) => digest(await audio.blob.arrayBuffer())

/** @param {string | undefined} identity @returns {[string, string]} */
function splitIdentity(identity) {
  const [ material = "", blob = "" ] = (identity ?? "").split(":")
  return [ material, blob ]
}

/**
 * Returns the storage and synthesis seals for the audio, or undefined for legacy audio
 * captured without receipts, which keeps its original contract. The seal covers the
 * chapter through its digest (computed once per book), not the serialized document,
 * and records the blob size so a restore need not hash the bytes again.
 * @param {AudioSource} source
 * @param {StoredAudio} audio
 * @param {CacheMaterial} cacheMaterial
 * @returns {Promise<{cacheIdentity: string, synthesisCacheIdentity: string, identityScheme: 2, blobBytes: number} | undefined>}
 */
export async function audioSeals(source, audio, cacheMaterial) {
  if (!audio.ttsReceipts?.length) return undefined
  const [ hashes, blobHash ] = await Promise.all([
    chapterSource(source, audio).then((serialized) => materialHashes(audio, serialized, source, cacheMaterial)),
    blobDigest(audio),
  ])
  return {
    cacheIdentity: hashes.storageHash + ":" + blobHash,
    synthesisCacheIdentity: hashes.profileHash + ":" + blobHash,
    identityScheme: 2,
    blobBytes: audio.blob.size,
  }
}

/**
 * The seals as written before scheme 2: over the whole serialized document, with the
 * blob hashed. Kept to verify (and in tests to fabricate) audio stored that way.
 * @param {AudioSource} source
 * @param {StoredAudio} audio
 * @param {CacheMaterial} cacheMaterial
 * @returns {Promise<{cacheIdentity: string, synthesisCacheIdentity: string} | undefined>}
 */
export async function legacyAudioSeals(source, audio, cacheMaterial) {
  if (!audio.ttsReceipts?.length) return undefined
  const [ hashes, blobHash ] = await Promise.all([
    materialHashes(audio, wholeDocumentSource(source, audio), source, cacheMaterial),
    blobDigest(audio),
  ])
  return { cacheIdentity: hashes.storageHash + ":" + blobHash, synthesisCacheIdentity: hashes.profileHash + ":" + blobHash }
}

/**
 * Scheme 2 trusts the stored identity: only the material digest is recomputed, and
 * the blob is hashed only when its size no longer matches the recorded one.
 * @param {AudioSource} source
 * @param {StoredAudio} audio
 * @param {CacheMaterial} cacheMaterial
 * @returns {Promise<boolean | "playback">}
 */
async function chapterSealUse(source, audio, cacheMaterial) {
  const hashes = await materialHashes(audio, await chapterSource(source, audio), source, cacheMaterial)
  const [ storedMaterial, storedBlob ] = splitIdentity(audio.cacheIdentity)
  const [ synthesisMaterial, synthesisBlob ] = splitIdentity(audio.synthesisCacheIdentity ?? audio.cacheIdentity)
  if (storedMaterial !== hashes.storageHash && storedMaterial !== hashes.profileHash) return false
  if (synthesisBlob !== storedBlob) return false
  if (audio.blobBytes !== audio.blob.size && await blobDigest(audio) !== storedBlob) return false
  return synthesisMaterial === hashes.profileHash ? true : "playback"
}

/**
 * Only a seal for this Rust processing profile permits a resumed synthesis to
 * skip the chapter. A verified pre-profile recording remains playable.
 * @param {AudioSource} source
 * @param {StoredAudio} audio
 * @param {CacheMaterial} cacheMaterial
 * @returns {Promise<boolean | "playback">} false for an invalid artifact
 */
export async function storedAudioUse(source, audio, cacheMaterial) {
  if (!audio.ttsReceipts?.length) {
    const legacy = !audio.cacheIdentity && !audio.synthesisCacheIdentity && !source.preferences.primary.session && !source.preferences.secondary?.session
    return legacy ? "playback" : false
  }
  if (!audio.cacheIdentity) return false
  try {
    if (audio.identityScheme === 2) return await chapterSealUse(source, audio, cacheMaterial)
    const seals = await legacyAudioSeals(source, audio, cacheMaterial)
    if (!seals) return false
    if (audio.cacheIdentity !== seals.cacheIdentity && audio.cacheIdentity !== seals.synthesisCacheIdentity) return false
    return (audio.synthesisCacheIdentity ?? audio.cacheIdentity) === seals.synthesisCacheIdentity ? true : "playback"
  } catch {
    return false
  }
}
