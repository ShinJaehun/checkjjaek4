import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["dialog", "coverImage", "coverPlaceholder"]
  static values = { autoOpen: Boolean }

  connect() {
    if (this.autoOpenValue) this.open()
  }

  disconnect() {
    this.restore()
  }

  coverImageTargetConnected(image) {
    if (image.complete && !image.naturalWidth) this.showCoverPlaceholder()
  }

  showCoverPlaceholder() {
    this.coverPlaceholderTarget.hidden = false
    this.coverImageTarget.remove()
  }

  open(event) {
    if (!this.hasDialogTarget || this.dialogTarget.open) return

    this.opener = event?.detail?.opener || event?.currentTarget || this.element.querySelector("[aria-haspopup='dialog']")
    if (this.opener && this.opener.getClientRects().length === 0) {
      this.opener = document.activeElement
    }
    if (event?.detail?.clearQuery) {
      const input = this.dialogTarget.querySelector("input[name='query']")
      this.queryToRestore = { input, value: input.value }
      input.value = ""
    }
    this.previousOverflow = document.body.style.overflow
    this.dialogTarget.showModal()
    document.body.style.overflow = "hidden"
  }

  close() {
    if (!this.hasDialogTarget) return

    this.dialogTarget.close()
    this.restore()
  }

  search(event) {
    const search = this.dispatch("search", { target: event.target, detail: { opener: this.opener } })
    if (search.defaultPrevented) event.preventDefault()
  }

  restore() {
    if (this.previousOverflow === undefined) return

    document.body.style.overflow = this.previousOverflow
    this.previousOverflow = undefined
    if (this.queryToRestore) {
      this.queryToRestore.input.value = this.queryToRestore.value
      this.queryToRestore = null
    }
    this.opener?.focus()
  }
}
