import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

export default class extends Controller {
  static values = { url: String }

  connect() {
    this.request = new AbortController()
    this.check(this.request.signal)
  }

  disconnect() {
    this.request.abort()
    clearTimeout(this.timer)
  }

  async check(signal) {
    try {
      const response = await fetch(this.urlValue, { cache: "no-store", signal })
      if (response.redirected || [401, 403, 404].includes(response.status)) return

      if (response.ok && response.headers.get("content-type")?.includes("text/vnd.turbo-stream.html")) {
        const stream = await response.text()
        if (!signal.aborted) Turbo.renderStreamMessage(stream)
      }
    } catch (error) {
      if (!(error instanceof TypeError) && error.name !== "AbortError") throw error
    }

    if (!signal.aborted) this.timer = setTimeout(() => this.check(signal), 3000)
  }
}
