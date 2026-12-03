// Speed and time left for a browser model download. The rule mirrors converter-core's
// ModelInstallOperation (exponential average of samples at least 250 ms apart), because the
// browser downloads in JavaScript and never goes through the Rust install operation.
const SAMPLE_WINDOW_MS = 250
const SMOOTHING = 0.5

export function createDownloadMeter(totalBytes, startedAt) {
  let speed = null
  let last = { at: startedAt, bytes: 0 }
  return {
    record(loadedBytes, at) {
      const loaded = Math.min(loadedBytes, totalBytes)
      if (at - last.at >= SAMPLE_WINDOW_MS) {
        const instant = (loaded - last.bytes) / ((at - last.at) / 1000)
        speed = speed === null ? instant : SMOOTHING * instant + (1 - SMOOTHING) * speed
        last = { at, bytes: loaded }
      }
      return {
        fraction: totalBytes > 0 ? loaded / totalBytes : 0,
        bytesPerSecond: speed,
        etaSeconds: speed > 0 ? (totalBytes - loaded) / speed : null,
      }
    },
  }
}

function formatBytes(bytes) {
  const units = [ "B", "KB", "MB", "GB" ]
  let value = bytes, unit = 0
  while (value >= 1000 && unit < units.length - 1) { value /= 1000; unit++ }
  return `${value.toFixed(unit === 0 ? 0 : 1)} ${units[unit]}`
}

function formatDuration(seconds) {
  const total = Math.max(1, Math.ceil(seconds))
  const hours = Math.floor(total / 3600), minutes = Math.floor(total % 3600 / 60), rest = total % 60
  if (hours) return `${hours}h ${minutes}m`
  if (minutes) return `${minutes}m ${rest}s`
  return `${rest}s`
}

/** `templates.progress` holds {percent}, {speed} and {eta}; `templates.measuring` only {percent}. */
export function describeProgress({ fraction, bytesPerSecond, etaSeconds }, templates) {
  const percent = String(Math.floor(Math.min(1, Math.max(0, fraction)) * 100))
  if (!(bytesPerSecond > 0) || etaSeconds === null) return templates.measuring.replace("{percent}", percent)
  return templates.progress.replace("{percent}", percent)
    .replace("{speed}", formatBytes(bytesPerSecond)).replace("{eta}", formatDuration(etaSeconds))
}
