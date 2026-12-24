import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["body", "dialog", "draft", "failed", "frame", "limit", "result", "selected"]
  static values = { max: Number, source: String }

  open() {
    const selected = Array.from(this.selectedTarget.children, book => book.cloneNode(true))
    this.draftTarget.replaceChildren(...selected)
    this.failedTarget.hidden = true
    this.frameTarget.src = this.sourceValue
    this.dialogTarget.showModal()
    this.sync()
  }

  finish() {
    this.selectedTarget.replaceChildren(...this.draftTarget.children)
    this.dialogTarget.close()
    this.bodyTarget.focus()
  }

  cancel() {
    this.dialogTarget.close()
  }

  closed() {
    this.frameTarget.removeAttribute("src")
    this.frameTarget.replaceChildren()
    this.draftTarget.replaceChildren()
  }

  add(event) {
    const result = event.currentTarget.closest("[data-key]")
    if (this.atLimit || this.isSelected(result)) return

    this.draftTarget.append(result.querySelector("template").content.cloneNode(true))
    this.sync()
  }

  remove(event) {
    event.currentTarget.closest("[data-key]").remove()
    this.sync()
  }

  unavailable(event) {
    event.preventDefault()
    this.frameTarget.replaceChildren()
    this.failedTarget.hidden = false
  }

  sync() {
    this.limitTarget.hidden = !this.atLimit
    for (const result of this.resultTargets) {
      const selected = this.isSelected(result)
      const button = result.querySelector("button")
      button.hidden = selected
      button.disabled = this.atLimit
      result.querySelector("[data-book-chosen]").hidden = !selected
    }
  }

  isSelected(result) {
    return Array.from(this.draftTarget.children).some(book =>
      ["key", "bookId", "isbn", "url"].some(key => result.dataset[key] && result.dataset[key] === book.dataset[key])
    )
  }

  get atLimit() {
    return this.draftTarget.childElementCount >= this.maxValue
  }
}
