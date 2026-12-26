import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["toggle"]

  close() {
    this.element.open = false
    this.toggleTarget.focus({ preventScroll: true })
  }
}
