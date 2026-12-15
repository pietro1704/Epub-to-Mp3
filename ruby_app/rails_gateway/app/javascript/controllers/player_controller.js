import { Controller } from "@hotwired/stimulus"
import { effectiveChapterDuration, updateMediaSessionPosition, wasmChapterDurationEstimates } from "runtime/chapter_duration"
import { loadConverterRuntime } from "runtime/converter_runtime"
import { ListenStarter } from "runtime/listen_start"
import { StreamPlayer } from "runtime/stream_player"
import { SleepTimer } from "runtime/sleep_timer"
import { saveSkipInterval, skipInterval } from "runtime/skip_interval"
import { keepScreenOnEnabled, saveKeepScreenOn, ScreenWakeHold } from "runtime/keep_screen_on"
import { remoteButtonsMode, remoteHandlers, saveRemoteButtonsMode } from "runtime/remote_buttons"
import { latencyObservations } from "runtime/latency_observation"
import { bookQueue, conversionWorkspace, readerSession } from "runtime/workspace_store"

export default class extends Controller {
  static targets = [ "start", "controls", "prev", "next", "chapter", "restart", "rate", "sleep", "rewindButton", "forwardButton", "skipBack", "skipForward", "remote", "keepScreen", "audio", "status", "text", "chips" ]
  static values = { strings: Object }

  async connect() {
    const lifecycle = this.lifecycle = {}
    loadConverterRuntime().then(wasm => {
      if (this.lifecycle !== lifecycle) return
      this.estimateDurations = wasmChapterDurationEstimates(wasm)
      this.resumeRule = typeof wasm.playback_resume_rewind_json_v1 === "function"
        ? request => JSON.parse(wasm.playback_resume_rewind_json_v1(JSON.stringify(request)))
        : null
      if (this.player) this.player.resumeRule = this.resumeRule
      this.keepScreenDefault = typeof wasm.keep_screen_on_options_json_v1 === "function" ? JSON.parse(wasm.keep_screen_on_options_json_v1()) : null
      this.wake = new ScreenWakeHold({
        rule: typeof wasm.keep_screen_on_json_v1 === "function" ? request => JSON.parse(wasm.keep_screen_on_json_v1(JSON.stringify(request))) : null,
      })
      this.visibility = () => this.syncWake()
      document.addEventListener("visibilitychange", this.visibility)
      this.render()
    }).catch(() => undefined)
    const workspace = await conversionWorkspace()
    if (this.lifecycle !== lifecycle) return
    let storage
    try { storage = window.localStorage } catch { /* The player works without bookmarks. */ }
    this.storage = storage
    this.player = new StreamPlayer({
      client: workspace.client, audio: this.audioTarget, storage, latency: latencyObservations,
      publish: detail => this.publish(detail), render: () => this.render(), resumeRule: this.resumeRule,
    })
    this.sleepTimer = new SleepTimer({ audio: this.audioTarget })
    const starter = new ListenStarter({
      workspace,
      convert: bookId => {
        const request = { bookId, started: false }
        document.dispatchEvent(new CustomEvent("reader:convert", { detail: request }))
        return request.started
      },
      listen: detail => this.listen(detail),
    })
    this.listenRequest = ({ detail }) => {
      const action = starter.request(detail)
      detail.blocked = action === "busy"
      detail.preparing = action === "convert"
    }
    document.addEventListener("reader:listen", this.listenRequest)
    this.unsubscribe = workspace.subscribe(({ activeBookId, activeJobId, snapshot, error }) => {
      this.bookId = activeBookId
      this.player.update(activeJobId, snapshot)
      starter.observe({ activeBookId, activeJobId })
      if (error || snapshot?.state === "failed") document.dispatchEvent(new CustomEvent("player:listen-settled"))
    })
  }

  listen(detail) {
    const source = bookQueue.snapshot().find(book => book.id === detail.bookId)
    const found = source?.document?.chapters.findIndex(chapter => chapter.index === detail.chapterIndex) ?? -1
    // Documents without explicit chapter indexes use the reader's own index as the position.
    this.player?.listenAt(found >= 0 ? found : Number(detail.chapterIndex) || 0, detail.pageText, detail.textOffset)
  }

  disconnect() {
    this.lifecycle = null
    document.removeEventListener("reader:listen", this.listenRequest)
    this.unsubscribe?.()
    document.removeEventListener("visibilitychange", this.visibility)
    this.wake?.update({ open: false })
    this.wake = null
    this.player?.stop()
    this.player = null
    this.sleepTimer?.cancel()
    this.sleepTimer = null
    this.clearMetadata()
  }

  publish(detail) {
    document.dispatchEvent(new CustomEvent("player:segment", { detail }))
    if (!detail) {
      readerSession.clearAudio(this.readerPlayback)
      this.readerPlayback = null
      return
    }
    // Conversion uses the zero-based source position even for a chapter range.
    // The reader addresses that source chapter by its canonical EPUB index.
    const source = bookQueue.snapshot().find(book => book.id === this.bookId)
    const chapter = source?.document?.chapters[detail.chapterIndex]
    if (chapter) {
      this.readerPlayback = { ...detail, bookId: source.id, chapterIndex: chapter.index }
      readerSession.followAudio(this.readerPlayback)
    }
  }

  start() { this.player?.start() }
  stop() { this.player?.stop() }
  // A jump made in the player is the reader asking to be taken along again.
  previous() { readerSession.followAgain(); this.player?.jump(this.player.neighbor(-1)?.index) }
  next() { readerSession.followAgain(); this.player?.jump(this.player.neighbor(1)?.index) }
  rewind() { this.player?.rewind(skipInterval(this.storage, "backward")) }
  forward() { this.player?.forward(skipInterval(this.storage, "forward")) }
  remoteChanged() {
    saveRemoteButtonsMode(this.storage, this.remoteTarget.value)
    this.metadataKey = null
    this.render()
  }
  keepScreenChanged() {
    saveKeepScreenOn(this.storage, this.keepScreenTarget.checked)
    this.syncWake()
  }
  syncWake() {
    if (!this.wake || !this.hasControlsTarget) return
    this.wake.update({ enabled: keepScreenOnEnabled(this.storage, this.keepScreenDefault), open: !this.controlsTarget.hidden })
  }
  skipChanged() {
    this.metadataKey = null
    saveSkipInterval(this.storage, "backward", Number(this.skipBackTarget.value))
    saveSkipInterval(this.storage, "forward", Number(this.skipForwardTarget.value))
    this.render()
  }
  jump() { readerSession.followAgain(); this.player?.jump(Number(this.chapterTarget.value)) }
  speed() { this.player?.setRate(Number(this.rateTarget.value)) }
  paused() { this.player?.paused() }
  resumed() { this.player?.resumed() }
  canPlay() { this.player?.canPlay() }
  playing() {
    this.player?.playing()
    document.dispatchEvent(new CustomEvent("player:listen-settled"))
  }
  timeUpdate() {
    this.player?.timeUpdate()
    this.sleepTimer?.tick()
    this.publishPositionState()
  }
  sleep() { this.sleepTimer?.set(Number(this.sleepTarget.value)) }
  ended() { this.player?.ended() }
  mediaError() {
    if (this.player?.hasCurrentAudio() && this.audioTarget.error) this.player.fail(this.audioTarget.error)
  }

  clearMetadata() {
    if (this.metadata && navigator.mediaSession?.metadata === this.metadata) navigator.mediaSession.metadata = null
    this.metadataKey = this.metadata = null
    this.handleRemote(null)
  }

  handleRemote(handlers) {
    for (const action of [ "seekbackward", "seekforward", "previoustrack", "nexttrack" ]) {
      try { navigator.mediaSession?.setActionHandler(action, handlers?.[action] ?? null) } catch { /* Unsupported action. */ }
    }
  }

  render() {
    const player = this.player
    if (!player || !this.lifecycle) return
    this.element.hidden = !player.chapters.length || [ "cancelled", "interrupted" ].includes(player.snapshot?.state) ||
      (player.snapshot?.state === "failed" && !player.snapshot?.outputs?.length)
    this.controlsTarget.hidden = !player.started
    this.startTarget.hidden = player.started
    if (!player.started) {
      this.clearMetadata()
      return
    }
    const entries = player.chapters
    const options = this.chapterTarget.options
    if (options.length !== entries.length || entries.some((entry, i) => options[i].value !== String(entry.index) || options[i].text !== entry.name)) {
      this.chapterTarget.replaceChildren(...entries.map(entry => new Option(entry.name, String(entry.index))))
    }
    this.chapterTarget.value = String(player.chapter)
    this.prevTarget.disabled = !player.neighbor(-1)
    this.nextTarget.disabled = !player.neighbor(1)
    this.rateTarget.value = String(player.rate)
    const back = skipInterval(this.storage, "backward"), ahead = skipInterval(this.storage, "forward")
    this.skipBackTarget.value = String(back)
    this.skipForwardTarget.value = String(ahead)
    this.remoteTarget.value = remoteButtonsMode(this.storage)
    this.keepScreenTarget.checked = keepScreenOnEnabled(this.storage, this.keepScreenDefault)
    this.syncWake()
    this.rewindButtonTarget.textContent = this.stringsValue.rewind.replace("{seconds}", back)
    this.forwardButtonTarget.textContent = this.stringsValue.forward.replace("{seconds}", ahead)
    this.restartTarget.hidden = !player.message
    const chunk = player.chunks.find(entry => entry.index === player.segment)
    this.textTarget.textContent = chunk?.text ?? ""
    this.statusTarget.textContent = player.error ?? (player.message ? this.stringsValue[player.message] :
      chunk ? this.stringsValue.segment + " " + (player.segment + 1) + " / " + player.chunks.length : this.stringsValue.waiting)
    const chips = this.chipsTarget.children
    if (chips.length !== player.chunks.length || player.chunks.some((entry, i) => chips[i].value !== entry.index + 1)) {
      this.chipsTarget.replaceChildren(...player.chunks.map(entry => {
        const li = document.createElement("li")
        li.value = entry.index + 1
        li.textContent = "#" + li.value
        return li
      }))
    }
    for (const li of chips) {
      if (li.value === player.segment + 1) li.setAttribute("aria-current", "true")
      else li.removeAttribute("aria-current")
    }
    if (navigator.mediaSession && typeof MediaMetadata === "function") {
      const key = JSON.stringify([ player.jobId, player.chapter ])
      if (key !== this.metadataKey) {
        this.metadataKey = key
        this.metadata = new MediaMetadata({ title: player.snapshot?.bookTitle || "Audiobook", artist: player.snapshot?.bookAuthor || "Converter",
          album: entries.find(entry => entry.index === player.chapter)?.name ?? "" })
        navigator.mediaSession.metadata = this.metadata
        this.handleRemote(remoteHandlers(remoteButtonsMode(this.storage), this.player, { backward: back, forward: ahead }))
      }
    }
    this.publishPositionState()
  }

  publishPositionState() {
    const player = this.player
    if (!player?.started || !navigator.mediaSession) return
    const chapter = player.chapters.find(entry => entry.index === player.chapter)
    const source = bookQueue.snapshot().find(book => book.id === this.bookId)
    const sourceChapter = source?.document?.chapters?.[player.chapter]
    const priorSeconds = player.chunks
      .filter(entry => entry.index < player.segment && Number.isFinite(entry.durationSeconds) && entry.durationSeconds > 0)
      .reduce((sum, entry) => sum + entry.durationSeconds, 0)
    const currentAudio = Number.isFinite(this.audioTarget.currentTime) && this.audioTarget.currentTime > 0
      ? this.audioTarget.currentTime : 0
    const { seconds } = effectiveChapterDuration({
      chapter,
      chunks: player.chunks,
      sourceChapter,
      measuredSeconds: Number.isFinite(this.audioTarget.duration) ? priorSeconds + this.audioTarget.duration : 0,
      estimateDurations: this.estimateDurations,
    })
    updateMediaSessionPosition(navigator.mediaSession, {
      duration: seconds,
      position: priorSeconds + currentAudio,
      playbackRate: player.rate,
    })
  }
}
