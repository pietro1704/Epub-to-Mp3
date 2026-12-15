// Sequential playback of the exact Rust-produced segment requested by the listener.
// An outstanding manifest, playback promise or timer belongs to one position.
const RATE_KEY = "epub-to-mp3:player-speed"
const RATES = [ 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3 ]
const positionKey = jobId => "epub-to-mp3:player-pos:" + jobId

export class StreamPlayer {
  // `resumeRule` is the Rust playback_resume_rewind_json_v1 contract (request in, {rewindSeconds} out).
  constructor({ client, audio, storage, latency, render, publish, interval = 300, resumeRule = null, now = Date.now }) {
    Object.assign(this, { client, audio, storage, latency, render, publish, interval, resumeRule, now })
    this.pausedAt = null
    this.chapters = []
    this.started = false
    this.generation = 0
    this.rate = 1
    try { this.rate = Number(storage?.getItem(RATE_KEY)) } catch { /* Storage is optional. */ }
    if (!RATES.includes(this.rate)) this.rate = 1
    this.resetSegment()
  }

  update(jobId, snapshot) {
    if (jobId !== this.jobId) {
      this.stop()
      this.jobId = jobId
    }
    this.snapshot = snapshot
    this.chapters = snapshot?.chapterProgress ?? []
    this.applyPendingListen()
    if (this.started && [ "cancelled", "interrupted" ].includes(snapshot?.state)) this.stop()
    this.render()
  }

  start() {
    if (this.started || !this.chapters.length) return
    let chapter = this.chapters[0].index
    let segment = 0
    try {
      const saved = JSON.parse(this.storage?.getItem(positionKey(this.jobId)) ?? "null")
      if (saved && this.chapters.some(entry => entry.index === saved.chapterIndex) &&
          Number.isSafeInteger(saved.segmentIndex) && saved.segmentIndex >= 0) {
        chapter = saved.chapterIndex
        segment = saved.segmentIndex
        // The audio the bookmark meant: a replaced manifest can reuse the same index.
        this.restoreText = typeof saved.segmentText === "string" ? saved.segmentText : null
      }
    } catch { /* An invalid bookmark starts at the first chapter. */ }
    this.started = true
    this.playJourney = this.latency.begin("progressive_playback", "play_requested")
    this.select(chapter, segment, true)
  }

  // Starts at, or moves to, the first segment of a chapter.
  listenAt(chapter, pageText = "", textOffset) {
    // With an offset the converter starts the audio at that word, so its first segment is the one.
    this.pageText = textOffset === undefined ? pageText : ""
    this.pendingOffset = textOffset
    // Announce the requested start at once: the reader follows it before the audio is audible.
    const requested = pageText.trim().split(/(?<=[.!?])\s+/)[0]?.slice(0, 200) ?? ""
    if (requested) this.publish({ jobId: this.jobId, chapterIndex: chapter, segmentIndex: 0, segmentText: requested })
    // Chapters appear as the conversion progresses: keep the request until the chapter exists.
    this.pendingListen = chapter
    this.applyPendingListen()
  }

  applyPendingListen() {
    const chapter = this.pendingListen
    if (chapter === undefined || !this.chapters.some(entry => entry.index === chapter)) return
    this.pendingListen = undefined
    this.textOffset = this.pendingOffset
    this.pendingOffset = undefined
    if (!this.started) {
      this.started = true
      this.playJourney = this.latency.begin("progressive_playback", "play_requested")
      this.select(chapter, 0, true)
    } else this.jump(chapter)
  }

  jump(chapter) {
    if (!this.started || !this.chapters.some(entry => entry.index === chapter)) return
    this.latency.cancel(this.seekJourney)
    this.seekJourney = this.latency.begin("seek", "seek_requested")
    this.select(chapter, 0, true)
  }

  neighbor(delta) {
    const index = this.chapters.findIndex(entry => entry.index === this.chapter)
    return this.chapters[index + delta]
  }

  setRate(rate) {
    if (!RATES.includes(rate)) return
    this.rate = this.audio.playbackRate = rate
    try { this.storage?.setItem(RATE_KEY, String(rate)) } catch { /* Optional. */ }
    this.timeUpdate()
  }

  resetSegment() {
    this.generation++
    this.pausedAt = null
    clearTimeout(this.timer)
    this.url = null
    this.chunks = []
    this.error = null
    this.message = null
    if (this.audio.hasAttribute("src")) {
      this.audio.pause()
      this.audio.removeAttribute("src")
      this.audio.load()
    }
    this.publish(null)
  }

  stop() {
    this.started = false
    this.latency.cancel(this.playJourney)
    this.latency.cancel(this.seekJourney)
    this.playJourney = this.seekJourney = null
    this.resetSegment()
    this.render()
  }

  // Replays audio that already exists: it never calls listenFrom, so synthesis keeps running.
  // Requests are serialised, so quick presses add up.
  rewind(seconds = 15) {
    const step = () => this.rewindBy(seconds)
    this.rewinding = (this.rewinding ?? Promise.resolve()).then(step, step)
    return this.rewinding
  }

  async rewindBy(seconds) {
    // currentSrc lags behind a source just assigned; url is current at once.
    if (!this.started || !this.url) return
    let offset = this.audio.currentTime - seconds
    if (offset >= 0) { this.audio.currentTime = offset; return }
    const { generation, jobId } = this
    let { chapter, segment, chunks } = this
    while (offset < 0) {
      let owner = chapter, list = chunks
      let previous = list.find(entry => entry.index === segment - 1)
      if (segment === 0) {
        const index = this.chapters.findIndex(entry => entry.index === chapter)
        const before = this.chapters[index - 1]
        if (!before) break
        owner = before.index
        try { list = (await this.client.getChapterManifest(jobId, owner))?.chunks ?? [] } catch { break }
        if (generation !== this.generation) return
        previous = list.at(-1)
      }
      if (!previous?.url || !Number.isFinite(previous.durationSeconds)) break
      chapter = owner
      chunks = list
      segment = previous.index
      offset += previous.durationSeconds
    }
    offset = Math.max(0, offset)
    if (chapter === this.chapter && segment === this.segment) { this.audio.currentTime = offset; return }
    await this.select(chapter, segment, false, false, { offset, paused: Boolean(this.audio.paused) })
  }

  // Seconds into the current chapter: the finished segments before this one plus the playhead.
  chapterPosition() {
    const before = this.chunks.filter(entry => entry.index < this.segment).map(entry => entry.durationSeconds)
    return (before.every(Number.isFinite) ? before.reduce((a, b) => a + b, 0) : 0) + this.audio.currentTime
  }

  // The listener paused: remember when and where. The end of a segment and internal source swaps are not pauses.
  paused() {
    if (!this.resumeRule || !this.hasCurrentAudio() || this.audio.ended) return
    this.pausedAt = { ms: this.now(), position: this.chapterPosition() }
  }

  // The listener resumed: the shared rule decides how far to step back, never past the chapter start.
  resumed() {
    const paused = this.pausedAt
    this.pausedAt = null
    if (!paused || !this.resumeRule || !this.hasCurrentAudio()) return
    const position = this.chapterPosition()
    let result
    try {
      result = this.resumeRule({
        pausedAtMs: paused.ms, nowMs: this.now(), positionSeconds: position,
        movedAfterPause: Math.abs(position - paused.position) > 0.5,
      })
    } catch { return }
    const seconds = position - (Number.isFinite(result?.positionSeconds) ? result.positionSeconds : position)
    if (seconds > 0) return this.rewind(seconds)
  }

  // Skips ahead through audio that already exists; it never calls listenFrom, so synthesis keeps running.
  forward(seconds = 15) {
    const step = () => this.forwardBy(seconds)
    this.rewinding = (this.rewinding ?? Promise.resolve()).then(step, step)
    return this.rewinding
  }

  async forwardBy(seconds) {
    if (!this.started || !this.url) return
    const { generation, jobId } = this
    let { chapter, segment, chunks } = this
    let current = chunks.find(entry => entry.index === segment)
    const duration = Number.isFinite(this.audio.duration) ? this.audio.duration : current?.durationSeconds
    let offset = this.audio.currentTime + seconds
    while (Number.isFinite(duration) && offset >= (current?.durationSeconds ?? duration)) {
      const length = current?.durationSeconds ?? duration
      let owner = chapter, list = chunks
      let next = list.find(entry => entry.index === segment + 1)
      if (!next) {
        const index = this.chapters.findIndex(entry => entry.index === chapter)
        const after = this.chapters[index + 1]
        if (!after) break
        owner = after.index
        try { list = (await this.client.getChapterManifest(jobId, owner))?.chunks ?? [] } catch { break }
        if (generation !== this.generation) return
        next = list.find(entry => entry.index === 0) ?? list[0]
      }
      if (!next?.url || !Number.isFinite(next.durationSeconds)) break
      chapter = owner
      chunks = list
      segment = next.index
      current = next
      offset -= length
    }
    const end = current?.durationSeconds ?? duration
    if (Number.isFinite(end)) offset = Math.min(offset, end)
    if (chapter === this.chapter && segment === this.segment) { this.audio.currentTime = offset; return }
    await this.select(chapter, segment, false, false, { offset, paused: Boolean(this.audio.paused) })
  }

  async select(chapter, segment, steer, advancing = false, resume = null) {
    this.resetSegment()
    const textOffset = this.textOffset
    this.textOffset = undefined
    this.resume = resume
    const generation = this.generation
    this.chapter = chapter
    this.segment = segment
    // A tentative next segment may not exist. Persist only confirmed positions.
    if (!advancing) this.bookmark()
    this.render()
    try {
      if (textOffset !== undefined || (steer && [ "queued", "running" ].includes(this.snapshot?.state))) {
        await this.client.listenFrom(this.jobId, chapter, ...(textOffset === undefined ? [] : [ textOffset ]))
        if (generation !== this.generation) return
      }
      await this.poll(generation, advancing)
    } catch (error) {
      if (generation === this.generation) this.fail(error)
    }
  }

  bookmark() {
    try {
      this.storage?.setItem(positionKey(this.jobId), JSON.stringify({ chapterIndex: this.chapter, segmentIndex: this.segment, segmentText: this.chunks?.find(entry => entry.index === this.segment)?.text?.slice(0, 80) }))
    } catch { /* Optional. */ }
  }

  async poll(generation, advancing) {
    const jobId = this.jobId
    const chapter = this.chapter
    let manifest = null
    try {
      manifest = await this.client.getChapterManifest(jobId, chapter)
    } catch (error) {
      if (generation !== this.generation) return
      if (this.snapshot?.state === "finished") return this.fail(error)
    }
    if (generation !== this.generation) return
    this.chunks = manifest?.chunks ?? []
    if (this.pageText && this.segment === 0) {
      // Start on the first segment that begins on the page being read.
      // Compared without spaces: markup joins list items and cells, and keeps &nbsp;.
      const bare = (/** @type {string} */ value) => value.replace(/\s+/g, "")
      const shown = bare(this.pageText)
      const onPage = this.chunks.find(entry => entry.text?.trim() && shown.includes(bare(entry.text).slice(0, 20)))
      if (onPage) { this.segment = onPage.index; this.bookmark() }
    }
    this.pageText = ""
    const restoreText = this.restoreText
    this.restoreText = null
    if (restoreText !== null && restoreText !== undefined && this.segment > 0) {
      const meant = this.chunks.find(entry => entry.index === this.segment)
      if (meant?.text !== undefined && !meant.text.startsWith(restoreText)) { this.segment = 0; this.bookmark() }
    }
    if (manifest?.legacyWholeChapter && this.segment > 0 && !advancing) {
      return this.fail(null, "unmapped")
    }
    const chunk = this.chunks.find(entry => entry.index === this.segment)
    if (chunk?.url) {
      this.url = chunk.url
      this.bookmark()
      this.audio.src = chunk.url
      this.audio.playbackRate = this.rate
      this.latency.record(this.playJourney, "audio_queued")
      const resume = this.resume
      this.resume = null
      if (resume) this.audio.currentTime = resume.offset
      this.render()
      if (resume?.paused) return this.announce()
      try {
        await this.audio.play()
      } catch (error) {
        if (generation === this.generation) this.fail(error)
      }
      return
    }
    const chapterDone = this.chapters.find(entry => entry.index === chapter)?.status === "completed"
    if (this.snapshot?.state === "failed" && !chapterDone) return this.fail(null, "unavailable")
    if (chapterDone || this.snapshot?.state === "finished") {
      if (advancing) return this.advanceChapter()
      return this.fail(null, "unavailable")
    }
    this.timer = setTimeout(() => this.poll(generation, advancing), this.interval)
  }

  advanceChapter() {
    const next = this.neighbor(1)
    if (next) return this.select(next.index, 0, true)
    try { this.storage?.removeItem(positionKey(this.jobId)) } catch { /* Optional. */ }
    this.stop()
  }

  fail(error, message) {
    this.error = error ? String(error.message ?? error) : null
    this.message = message ?? "unavailable"
    this.latency.cancel(this.playJourney)
    this.latency.cancel(this.seekJourney)
    this.render()
  }

  hasCurrentAudio() {
    return this.started && this.url && this.audio.currentSrc === this.url
  }

  canPlay() {
    if (this.hasCurrentAudio()) this.latency.record(this.playJourney, "audio_playable")
  }

  playing() {
    if (this.hasCurrentAudio()) this.announce()
  }

  announce() {
    const chunk = this.chunks.find(entry => entry.index === this.segment)
    this.error = this.message = null
    const sentence = this.sentence = this.sentenceAt(chunk)
    this.publish({ jobId: this.jobId, chapterIndex: this.chapter, segmentIndex: this.segment, segmentText: chunk?.text ?? "", ...(sentence ? { sentence } : {}) })
    this.render()
  }

  // The sentence being heard, as code points of the segment text; none without marks.
  sentenceAt(chunk) {
    if (!chunk?.marks?.length) return undefined
    const next = chunk.marks.findIndex(mark => mark.audioStart > this.audio.currentTime)
    const index = next === -1 ? chunk.marks.length : next
    return [ chunk.marks[index - 1]?.sourceOffset ?? 0, chunk.marks[index]?.sourceOffset ?? Array.from(chunk.text ?? "").length ]
  }

  timeUpdate() {
    if (!this.hasCurrentAudio() || this.audio.currentTime <= 0) return
    const heard = this.sentenceAt(this.chunks.find(entry => entry.index === this.segment))
    if (heard && heard[0] !== this.sentence?.[0]) this.announce()
    if (this.latency.record(this.playJourney, "audio_audible")) {
      this.latency.finish(this.playJourney)
      this.playJourney = null
    }
    if (this.latency.record(this.seekJourney, "seek_target_reached")) {
      this.latency.finish(this.seekJourney)
      this.seekJourney = null
    }
    if (this.chapters.find(entry => entry.index === this.chapter)?.status !== "completed") return
    const remaining = this.chunks.filter(chunk => chunk.index > this.segment).map(chunk => chunk.durationSeconds)
    if (!Number.isFinite(this.audio.duration) || !remaining.every(Number.isFinite)) return
    const seconds = Math.max(0, this.audio.duration - this.audio.currentTime) + remaining.reduce((a, b) => a + b, 0)
    const generation = this.generation
    this.client.playbackFeedback(this.jobId, this.chapter, seconds, this.rate).catch(error => {
      if (generation === this.generation) this.fail(error)
    })
  }

  ended() {
    if (this.hasCurrentAudio()) this.select(this.chapter, this.segment + 1, false, true)
  }
}
