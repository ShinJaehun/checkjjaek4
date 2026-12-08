import { Controller } from "@hotwired/stimulus"
import { acquireContentEditLock } from "controllers/content_edit_lock"

export default class extends Controller {
  static targets = ["editable", "blocked"]
  static values = { key: String }

  connect() {
    this.activate()
  }

  editableTargetConnected(target) {
    target.inert = !this.editable
  }

  disconnect() {
    this.lock?.disconnect()
    this.lock = null
  }

  async activate() {
    if (this.lock) return

    this.setEditable(false)
    if (document.documentElement.hasAttribute("data-turbo-preview")) return

    const lock = acquireContentEditLock(this.keyValue, this.element)
    this.lock = lock
    const acquired = await lock.ready
    if (this.lock !== lock) return

    this.setEditable(acquired)
    this.blockedTarget.hidden = acquired
  }

  suspend() {
    this.setEditable(false)
    this.lock?.release()
    this.lock = null
  }

  finish(event) {
    if (event.target.id !== "jjaek-publish-form") return

    const response = event.detail.fetchResponse
    const saved = response.statusCode === 204 && response.header("X-Jjaek-Saved-Location")
    const conflicted = response.statusCode === 409 && response.header("X-Jjaek-Conflict-Location")
    if (saved || conflicted) this.suspend()
  }

  guardSubmit(event) {
    if (this.editableTargets.includes(event.target) && !this.editable) {
      event.preventDefault()
    }
  }

  setEditable(editable) {
    this.editable = editable
    this.editableTargets.forEach(target => { target.inert = !editable })
  }
}
