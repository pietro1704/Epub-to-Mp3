// Keeps one phonemizer module alive per voice instead of instantiating the
// WASM module and unpacking its ~8 MB data package for every segment. The
// module prints its result through a callback fixed at creation, so each call
// hands it a fresh sink that the callback reads through `current`.

/**
 * @typedef {{ids: unknown, phonemes: unknown, error: string | undefined}} PhonemizerResult
 * @typedef {{callMain: (args: string[]) => unknown}} PhonemizerModule
 * @param {(sink: PhonemizerResult) => Promise<PhonemizerModule>} create builds a module whose print/printErr fill the given sink
 */
export function createPhonemizerSession(create) {
  /** @type {Promise<PhonemizerModule> | undefined} */
  let module
  /** @type {PhonemizerResult} */
  let current = { ids: undefined, phonemes: undefined, error: undefined }
  /** @type {PhonemizerResult} */
  const proxy = {
    get ids() { return current.ids }, set ids(value) { current.ids = value },
    get phonemes() { return current.phonemes }, set phonemes(value) { current.phonemes = value },
    get error() { return current.error }, set error(value) { current.error = value },
  }
  /** @param {string[]} args */
  async function attempt(args) {
    current = { ids: undefined, phonemes: undefined, error: undefined }
    const result = current
    const loaded = await (module ??= create(proxy))
    loaded.callMain(args)
    return result
  }
  return {
    /** @param {string[]} args */
    async phonemize(args) {
      try {
        return await attempt(args)
      } catch (error) {
        // A module that threw is not trusted again: retry once on a fresh one.
        module = undefined
        try {
          return await attempt(args)
        } catch {
          module = undefined
          throw error
        }
      }
    },
    /** Drops the module so the next segment builds a new one. */
    reset() { module = undefined },
  }
}
