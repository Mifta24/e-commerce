import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["checkout"]

  check() {
    const invalid = this.element.querySelector(":invalid") !== null
    this.checkoutTarget.classList.toggle("disabled", invalid)
    this.checkoutTarget.setAttribute("aria-disabled", invalid)
    this.checkoutTarget.tabIndex = invalid ? -1 : 0
  }
}