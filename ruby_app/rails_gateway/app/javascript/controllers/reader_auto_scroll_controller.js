import { Controller } from "@hotwired/stimulus"
import { readerSession } from "runtime/workspace_store"

export default class extends Controller {
  connect() {
    this.unsubscribe = readerSession.subscribe(({ preferences }) => {
      this.element.defaultChecked = preferences.followAudio
      this.element.checked = preferences.followAudio
    })
  }

  disconnect() { this.unsubscribe() }

  change() {
    readerSession.setPreferences({
      ...readerSession.state.preferences,
      followAudio: this.element.checked,
    })
  }
}
