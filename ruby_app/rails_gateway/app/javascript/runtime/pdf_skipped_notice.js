/**
 * The notice for PDF pages without selectable text, as on the iPhone.
 * @param {number | undefined} count @param {string} one @param {string} other pattern with `{count}`
 */
export function skippedPagesNotice(count, one, other) {
  if (!count || count < 1) return ""
  return count === 1 ? one : other.replace("{count}", String(count))
}
