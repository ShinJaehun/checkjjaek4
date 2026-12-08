import { Controller } from "@hotwired/stimulus"
import { acquireContentEditLock } from "controllers/content_edit_lock"

export default class extends Controller {
  static targets = ["actions", "display", "form", "blocked"]
  static values = { key: String }

  connect() {
    this.resume()
  }

  disconnect() {
    this.lock?.disconnect()
    this.lock = null
  }

  resume() {
    if (this.hasFormTarget && !this.formTarget.classList.contains("hidden")) {
      this.open()
    }
  }

  async open() {
    if (this.lock || document.documentElement.hasAttribute("data-turbo-preview")) return

    this.formTarget.inert = true
    const lock = acquireContentEditLock(this.keyValue, this.element)
    this.lock = lock
    const acquired = await lock.ready
    if (this.lock !== lock) return

    this.blockedTarget.hidden = acquired
    if (!acquired) {
      this.close()
      return
    }

    this.formTarget.inert = false
    this.actionsTarget.classList.add("hidden")
    this.displayTarget.classList.add("hidden")
    this.formTarget.classList.remove("hidden")
    this.formTarget.querySelector("textarea")?.focus()
  }

  cancel() {
    if (this.formTarget.querySelector("form").hasAttribute("aria-busy")) return

    this.close()
  }

  close() {
    if (!this.lock) return

    const form = this.formTarget.querySelector("form")
    form.reset()
    form.querySelector("textarea").value = this.displayTarget.textContent
    this.formTarget.classList.add("hidden")
    this.displayTarget.classList.remove("hidden")
    this.actionsTarget.classList.remove("hidden")
    this.lock.release()
    this.lock = null
  }

  guardSubmit(event) {
    if (!this.lock || this.formTarget.inert) event.preventDefault()
  }
}
