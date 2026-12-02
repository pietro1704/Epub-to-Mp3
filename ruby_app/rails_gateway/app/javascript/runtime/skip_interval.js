// iPhone Settings > Playback: skip forward and backward are each 15, 30, 45 or 60 seconds.
export const SKIP_INTERVALS = [ 15, 30, 45, 60 ]
const DEFAULT = 15
const key = direction => `epub-to-mp3:skip-${direction}`

export function skipInterval(storage, direction) {
  let value
  try { value = Number(storage?.getItem(key(direction))) } catch { /* Storage is optional. */ }
  return SKIP_INTERVALS.includes(value) ? value : DEFAULT
}

export function saveSkipInterval(storage, direction, seconds) {
  if (!SKIP_INTERVALS.includes(seconds)) return
  try { storage?.setItem(key(direction), String(seconds)) } catch { /* Optional. */ }
}
