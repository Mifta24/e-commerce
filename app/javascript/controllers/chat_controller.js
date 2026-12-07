// Stimulus controller for the chat conversation: scrolls to the bottom whenever a new message arrives, and resets the form after a message is sent successfully
import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["list", "form"]

  // watches the message list: whenever a new bubble is added, scroll to the bottom
  connect() {
    this.scrollToBottom()
    this.observer = new MutationObserver(() => this.scrollToBottom())
    this.observer.observe(this.listTarget, { childList: true })
  }

  // stop watching the message list when the controller is disconnected
  disconnect() {
    this.observer.disconnect()
  }

  // reset the form after a message is sent successfully
  reset(event) {
    if (!event.detail.success) return // failed: keep what the user typed

    this.formTarget.reset()
    this.formTarget.querySelector("textarea").focus()
  }

  // scroll the message list to the bottom
  scrollToBottom() {
    this.listTarget.scrollTop = this.listTarget.scrollHeight
  }
}