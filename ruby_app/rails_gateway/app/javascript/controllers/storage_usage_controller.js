import { Controller } from "@hotwired/stimulus"
import { formatBytes, storageSummary } from "runtime/storage_usage"

/** Settings > Storage: space used against the budget, refreshed on demand (iPhone settings.storageUsage). */
export default class extends Controller {
  static targets = [ "bar", "text" ]
  static values = { template: String, full: String }

  connect() { this.refresh() }

  async refresh() {
    let estimate
    try { estimate = await navigator.storage?.estimate?.() } catch { /* Shown as nothing used. */ }
    const { used, budget, fraction, full } = storageSummary(estimate)
    this.barTarget.max = 1
    this.barTarget.value = fraction
    this.textTarget.textContent = this.templateValue.replace("{used}", formatBytes(used)).replace("{budget}", formatBytes(budget)) + (full ? ` ${this.fullValue}` : "")
  }
}
