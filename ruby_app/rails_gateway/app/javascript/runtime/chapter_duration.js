// The Unicode `White_Space` property (Rust `char::is_whitespace`).
function isUnicodeWhiteSpace(codePoint) {
  return (codePoint >= 0x09 && codePoint <= 0x0d) || codePoint === 0x20 || codePoint === 0x85
    || codePoint === 0xa0 || codePoint === 0x1680 || (codePoint >= 0x2000 && codePoint <= 0x200a)
    || codePoint === 0x2028 || codePoint === 0x2029 || codePoint === 0x202f || codePoint === 0x205f
    || codePoint === 0x3000
}

/**
 * Words of `text` from Unicode scalar `textOffset` on: runs of scalars without the Unicode
 * `White_Space` property, as `converter_core::chapter_duration::word_count` counts them
 * (pinned by the shared `chapterWordCount` contract case).
 */
export function chapterWordCount(text, textOffset = 0) {
  let words = 0
  let inWord = false
  let skipped = 0
  for (const scalar of text) {
    if (skipped < textOffset) {
      skipped++
      continue
    }
    if (isUnicodeWhiteSpace(scalar.codePointAt(0))) inWord = false
    else if (!inWord) {
      inWord = true
      words++
    }
  }
  return words
}

/**
 * converter-core's pre-synthesis chapter duration estimates through converter-wasm
 * (`chapter_duration_estimates_json_v1`). The web keeps no copy of the formula, and only
 * word counts cross the boundary, never the chapter text. The last count is kept, so the
 * MediaSession tick does not recount an unchanged chapter.
 */
export function wasmChapterDurationEstimates(wasm) {
  let counted = null
  const words = (text, textOffset) => {
    if (counted?.text !== text || counted.textOffset !== textOffset) {
      counted = { text, textOffset, words: chapterWordCount(text, textOffset) }
    }
    return counted.words
  }
  return chapters => JSON.parse(wasm.chapter_duration_estimates_json_v1(JSON.stringify({
    chapters: chapters.map(({ index, text, words: given, chars, textOffset }) => ({
      ...(index === undefined ? {} : { index }),
      ...(text === undefined
        ? {
            ...(given === undefined ? {} : { words: given }),
            ...(chars === undefined ? {} : { chars }),
            ...(textOffset === undefined ? {} : { textOffset }),
          }
        : { words: words(text, textOffset ?? 0) }),
    })),
  })))
}

/**
 * Estimates one chapter's duration in seconds through `converter-core`.
 * Returns `0` when the converter runtime is unavailable or the span is empty.
 */
export function estimateChapterDuration(entry, { estimateDurations } = {}) {
  if (!entry || typeof estimateDurations !== "function") return 0
  if (entry.text === undefined && !(entry.chars > 0)) return 0
  const result = estimateDurations([ entry ])
  const seconds = result?.seconds?.[0]
  return Number.isFinite(seconds) && seconds > 0 ? seconds : 0
}

/**
 * Effective chapter duration shared by MediaSession and in-app playback views:
 * measured audio length when finalized, or converter-core's pre-synthesis
 * estimate while pending or streaming.
 */
export function effectiveChapterDuration({
  chapter,
  chunks = [],
  sourceChapter,
  measuredSeconds = 0,
  textOffset = 0,
  estimateDurations,
} = {}) {
  let measured = Number.isFinite(measuredSeconds) && measuredSeconds > 0 ? measuredSeconds : 0
  const chunkSeconds = chunks
    .map(chunk => chunk?.durationSeconds)
    .filter(value => Number.isFinite(value) && value > 0)
    .reduce((sum, value) => sum + value, 0)
  if (chunkSeconds > measured) measured = chunkSeconds

  const recorded = Number.isFinite(chapter?.durationSeconds) && chapter.durationSeconds > 0
    ? chapter.durationSeconds
    : 0
  const estimated = recorded > 0
    ? recorded
    : estimateChapterDuration({
        index: chapter?.index,
        ...(sourceChapter?.text !== undefined ? { text: sourceChapter.text } : {}),
        ...(chapter?.chars !== undefined ? { chars: chapter.chars } : {}),
        ...(textOffset > 0 ? { textOffset } : {}),
      }, { estimateDurations })

  const inProgress = chapter?.status === "running" || chapter?.status === "processing"
  if (inProgress) {
    const seconds = Math.max(measured, estimated)
    return { seconds, estimated: seconds > 0 }
  }
  if (measured > 0) return { seconds: measured, estimated: false }
  if (recorded > 0) return { seconds: recorded, estimated: chapter?.status !== "completed" }
  return { seconds: estimated, estimated: estimated > 0 }
}

/** Publishes chapter duration and position to `navigator.mediaSession` when supported. */
export function updateMediaSessionPosition(mediaSession, { duration, position = 0, playbackRate = 1 } = {}) {
  if (!mediaSession || typeof mediaSession.setPositionState !== "function") return
  if (!Number.isFinite(duration) || duration <= 0) return
  const rate = Number.isFinite(playbackRate) && playbackRate > 0 ? playbackRate : 1
  const clampedPosition = Number.isFinite(position) ? Math.min(Math.max(0, position), duration) : 0
  try {
    mediaSession.setPositionState({ duration, playbackRate: rate, position: clampedPosition })
  } catch { /* Unsupported MediaSession state. */ }
}
