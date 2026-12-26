import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["dialog", "frame"]

  remember(event) {
    this.trigger = event.currentTarget
  }

  open(event) {
    if (event.target === this.frameTarget && !this.dialogTarget.open) this.dialogTarget.showModal()
  }

  dismiss(event) {
    event.preventDefault()
    this.close()
  }

  backdrop(event) {
    if (event.target === this.dialogTarget) this.close()
  }

  saved(event) {
    if (event.detail.success) this.close()
  }

  close() {
    this.clear()
    this.trigger?.focus({ preventScroll: true })
    this.trigger = null
  }

  clear() {
    if (!this.hasFrameTarget) return

    if (this.dialogTarget.open) this.dialogTarget.close()
    // Replace the frame so any response still in flight belongs to a detached frame.
    const emptyFrame = this.frameTarget.cloneNode(false)
    for (const attribute of ["src", "busy", "aria-busy", "complete"]) emptyFrame.removeAttribute(attribute)
    const input = this.frameTarget.querySelector('input[type="password"]')
    if (input) input.value = ""
    this.frameTarget.replaceChildren()
    this.frameTarget.replaceWith(emptyFrame)
  }
}
