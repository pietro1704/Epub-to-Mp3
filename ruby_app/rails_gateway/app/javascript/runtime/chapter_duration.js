/**
 * converter-core's pre-synthesis chapter duration estimates through converter-wasm
 * (`chapter_duration_estimates_json_v1`). The web keeps no copy of the formula.
 */
export function wasmChapterDurationEstimates(wasm) {
  return chapters => JSON.parse(wasm.chapter_duration_estimates_json_v1(JSON.stringify({
    chapters: chapters.map(({ index, text, chars, textOffset }) => ({
      ...(index === undefined ? {} : { index }),
      ...(text === undefined ? {} : { text }),
      ...(chars === undefined ? {} : { chars }),
      ...(textOffset === undefined ? {} : { textOffset }),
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
