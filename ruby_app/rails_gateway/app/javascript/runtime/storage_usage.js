// Used storage against a budget, as on iPhone Settings (default budget 2 GB, never above the browser quota).
const GB = 1024 ** 3
export const DEFAULT_BUDGET_BYTES = 2 * GB

export function storageSummary(estimate) {
  const used = Number.isFinite(estimate?.usage) && estimate.usage > 0 ? estimate.usage : 0
  const quota = Number.isFinite(estimate?.quota) && estimate.quota > 0 ? estimate.quota : Infinity
  const budget = Math.min(DEFAULT_BUDGET_BYTES, quota)
  return { used, budget, fraction: Math.min(1, used / budget), full: used >= budget }
}

export function formatBytes(value) {
  const units = [ "B", "KB", "MB", "GB", "TB" ]
  let size = Math.max(0, value)
  let unit = 0
  while (size >= 1024 && unit < units.length - 1) { size /= 1024; unit++ }
  return `${Number(size.toFixed(2))} ${units[unit]}`
}
