// Stub (red): creates a phonemizer module per call, as the runtime did before.
export function createPhonemizerSession(create) {
  return {
    async phonemize(args) {
      const state = { ids: undefined, phonemes: undefined, error: undefined }
      const module = await create(state)
      module.callMain(args)
      return state
    },
  }
}
