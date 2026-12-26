import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["name"]

  connect() {
    this.nameTarget.focus({ preventScroll: true })
    const behavior = window.matchMedia("(prefers-reduced-motion: reduce)").matches ? "instant" : "smooth"
    this.element.scrollIntoView({ behavior, block: "nearest" })
  }
}
