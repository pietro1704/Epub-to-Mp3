import { Controller } from "@hotwired/stimulus"
import { formatBytes, storageSummary } from "runtime/storage_usage"
import { libraryWorkspace } from "runtime/library_workspace"

/** Settings > Storage: space used against the budget, refreshed on demand (iPhone settings.storageUsage). */
export default class extends Controller {
  static targets = [ "bar", "text" ]
  static values = { template: String, full: String, confirm: String }

  connect() { this.refresh() }

  /** Frees the stored book files; library entries stay (iPhone "clear downloads"). */
  async clear() {
    if (!window.confirm(this.confirmValue)) return
    try { await (await libraryWorkspace()).books.clearDownloads() } catch (error) { console.error(error) }
    this.refresh()
  }

  async refresh() {
    let estimate
    try { estimate = await navigator.storage?.estimate?.() } catch { /* Shown as nothing used. */ }
    const { used, budget, fraction, full } = storageSummary(estimate)
    this.barTarget.max = 1
    this.barTarget.value = fraction
    this.textTarget.textContent = this.templateValue.replace("{used}", formatBytes(used)).replace("{budget}", formatBytes(budget)) + (full ? ` ${this.fullValue}` : "")
  }
}
