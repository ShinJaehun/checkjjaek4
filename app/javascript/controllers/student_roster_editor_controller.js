import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["number", "up", "down", "deactivate"]

  connect() {
    this.refreshMoves()
  }

  up(event) {
    this.move(event, -1)
  }

  down(event) {
    this.move(event, 1)
  }

  toggle(event) {
    const button = event.currentTarget
    const row = button.closest(this.rowSelector)
    const field = this.deactivateTargets.find((target) => row.contains(target))
    const marked = field.value === "0"
    field.value = marked ? "1" : "0"
    button.setAttribute("aria-pressed", String(marked))
    this.refreshMoves()
  }

  move(event, offset) {
    const row = event.currentTarget.closest(this.rowSelector)
    const rows = this.activeRows()
    const index = rows.indexOf(row)
    const neighbor = rows[index + offset]
    if (index < 0 || !neighbor) return

    const number = this.numberTargets.find((target) => row.contains(target))
    const neighborNumber = this.numberTargets.find((target) => neighbor.contains(target))
    const previousNumber = number.value
    number.value = neighborNumber.value
    neighborNumber.value = previousNumber

    if (offset < 0) {
      neighbor.before(row)
    } else {
      neighbor.after(row)
    }
    this.refreshMoves()
    row.focus()
  }

  refreshMoves() {
    const rows = this.activeRows()
    this.upTargets.forEach((button) => {
      button.disabled = rows.indexOf(button.closest(this.rowSelector)) < 1
    })
    this.downTargets.forEach((button) => {
      const index = rows.indexOf(button.closest(this.rowSelector))
      button.disabled = index < 0 || index === rows.length - 1
    })
  }

  activeRows() {
    return this.deactivateTargets.filter((field) => field.value === "0").map((field) => field.closest(this.rowSelector))
  }

  get rowSelector() {
    return `[data-${this.identifier}-target~="row"]`
  }
}
