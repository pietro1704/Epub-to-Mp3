// iPhone Settings > Playback > headset and car buttons: next/previous change chapter or skip seconds.
export const REMOTE_MODES = [ "chapter", "skip" ]
const KEY = "epub-to-mp3:remote-buttons"

export function remoteButtonsMode(storage) {
  let value
  try { value = storage?.getItem(KEY) } catch { /* Storage is optional. */ }
  return REMOTE_MODES.includes(value) ? value : "chapter"
}

export function saveRemoteButtonsMode(storage, mode) {
  if (!REMOTE_MODES.includes(mode)) return
  try { storage?.setItem(KEY, mode) } catch { /* Optional. */ }
}

/** Media Session action handlers; seek actions skip seconds in both modes. */
export function remoteHandlers(mode, player, { forward, backward }) {
  const handlers = {
    seekbackward: details => player.rewind(details?.seekOffset || backward),
    seekforward: details => player.forward(details?.seekOffset || forward),
  }
  if (mode === "skip") {
    handlers.nexttrack = () => player.forward(forward)
    handlers.previoustrack = () => player.rewind(backward)
  } else {
    handlers.nexttrack = () => { const next = player.neighbor(1); if (next != null) player.jump(next) }
    handlers.previoustrack = () => { const previous = player.neighbor(-1); if (previous != null) player.jump(previous) }
  }
  return handlers
}
