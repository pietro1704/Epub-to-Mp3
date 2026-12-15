// "Keep screen on" (KEEP-SCREEN-ON-SETTING-20261214): off by default, held with the Screen Wake
// Lock API while the player is open and the page is visible. converter-core owns the rule.
const KEY = "epub-to-mp3:keep-screen-on"

export function keepScreenOnEnabled(storage, rules) {
  let stored
  try { stored = storage?.getItem(KEY) } catch { /* Storage is optional. */ }
  if (stored === "true") return true
  if (stored === "false") return false
  return rules?.defaultEnabled === true
}

export function saveKeepScreenOn(storage, enabled) {
  try { storage?.setItem(KEY, String(Boolean(enabled))) } catch { /* Optional. */ }
}

export class ScreenWakeHold {
  // `rule` is converter-core's wasm `keep_screen_on_json_v1` (request object in, `{hold}` out);
  // without it nothing is ever held.
  constructor({ wakeLock = globalThis.navigator?.wakeLock, rule, isVisible = () => globalThis.document?.visibilityState === "visible" } = {}) {
    Object.assign(this, { wakeLock, rule, isVisible, sentinel: null, open: false, enabled: false })
  }

  update({ enabled = this.enabled, open = this.open } = {}) {
    this.enabled = enabled
    this.open = open
    const hold = this.rule?.({ enabled, readerOpen: open, foreground: this.isVisible() })?.hold === true
    return hold ? this.acquire() : this.release()
  }

  async acquire() {
    if (this.sentinel || !this.wakeLock?.request) return
    try {
      const sentinel = await this.wakeLock.request("screen")
      sentinel.addEventListener?.("release", () => { if (this.sentinel === sentinel) this.sentinel = null })
      this.sentinel = sentinel
    } catch { /* Denied (battery saver or hidden page): the screen just dims as usual. */ }
  }

  async release() {
    const sentinel = this.sentinel
    this.sentinel = null
    try { await sentinel?.release() } catch { /* Already released. */ }
  }
}
