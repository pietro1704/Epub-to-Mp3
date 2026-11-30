// Asking to listen is never silent. As on iPhone, a book without a usable conversion starts
// one and plays from the requested point; the request waits for that conversion's job.
export class ListenStarter {
  /** @param {{workspace: any, convert: (bookId: string) => boolean, listen: (detail: any) => void}} dependencies */
  constructor({ workspace, convert, listen }) {
    Object.assign(this, { workspace, convert, listen })
    this.waiting = null
  }

  /** @returns {"play" | "convert" | "busy"} "busy": another book's conversion holds the queue. */
  request(detail) {
    const { state, draining } = this.workspace
    const own = state.activeBookId === detail.bookId
    if (own && [ "converting", "finished" ].includes(state.phase)) {
      this.waiting = null
      this.listen(detail)
      return "play"
    }
    const starting = draining && this.waiting?.detail.bookId === detail.bookId
    if (!starting) {
      if (draining || state.phase === "converting" || state.queuePaused || state.queue?.length) return "busy"
    }
    this.waiting = { detail, previousJobId: starting ? this.waiting.previousJobId : state.activeJobId }
    if (!starting && !this.convert(detail.bookId)) {
      this.waiting = null
      return "busy"
    }
    return "convert"
  }

  /** Call after the player has seen the same state. */
  observe(state) {
    const waiting = this.waiting
    if (!waiting || state.activeBookId !== waiting.detail.bookId || !state.activeJobId ||
        state.activeJobId === waiting.previousJobId) return
    this.waiting = null
    this.listen(waiting.detail)
  }
}
