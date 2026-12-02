// Mirrors iPhone SleepPlaybackTimer: wall-clock expiry, then a 10 s fade (20 half-second steps)
// and a pause. Volume is restored on every exit so the next playback is unaffected.
const STEPS = 20
const STEP_MS = 500

export class SleepTimer {
  constructor({ audio, now = Date.now, sleep = ms => new Promise(resolve => setTimeout(resolve, ms)), onChange = () => {} }) {
    Object.assign(this, { audio, now, sleep, onChange })
    this.expiresAt = null
    this.fading = null
    this.cancelled = false
  }

  // Positive minutes arm the timer; zero or less cancels it.
  set(minutes) {
    if (!(minutes > 0)) return this.cancel()
    this.cancelled = false
    this.expiresAt = this.now() + minutes * 60000
    this.onChange()
  }

  cancel() {
    this.cancelled = true
    this.expiresAt = null
    this.onChange()
  }

  get remainingSeconds() {
    return this.expiresAt === null ? 0 : Math.max(0, Math.ceil((this.expiresAt - this.now()) / 1000))
  }

  // Called from the audio time update; resolves when a started fade has finished.
  tick() {
    if (this.expiresAt === null) return this.fading
    if (this.expiresAt - this.now() > 0) { this.onChange(); return this.fading }
    this.expiresAt = null
    if (this.fading) return this.fading
    this.cancelled = false
    this.onChange()
    this.fading = this.fade().finally(() => { this.fading = null })
    return this.fading
  }

  async fade() {
    const original = this.audio.volume
    try {
      for (let step = STEPS; step >= 0; step--) {
        if (this.cancelled) return
        this.audio.volume = original * (step / STEPS)
        await this.sleep(STEP_MS)
      }
      if (!this.cancelled) this.audio.pause()
    } finally {
      this.audio.volume = original
    }
  }
}
