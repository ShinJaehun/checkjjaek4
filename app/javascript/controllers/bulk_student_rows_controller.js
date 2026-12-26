import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["row", "submit"]
  static values = { startNumber: Number, capacity: Number, numberFormat: String }

  connect() {
    this.refreshRows()
  }

  up(event) {
    const row = event.currentTarget.closest("[data-student-registration-row]")
    const previous = row.previousElementSibling
    if (!previous) return

    previous.before(row)
    this.refreshRows()
    row.querySelector("input").focus()
  }

  down(event) {
    const row = event.currentTarget.closest("[data-student-registration-row]")
    const next = row.nextElementSibling
    if (!next) return

    next.after(row)
    this.refreshRows()
    row.querySelector("input").focus()
  }

  remove(event) {
    const row = event.currentTarget.closest("[data-student-registration-row]")
    const neighbor = row.nextElementSibling || row.previousElementSibling
    row.remove()
    this.refreshRows()
    neighbor?.querySelector("input").focus()
  }

  refreshRows() {
    const rows = this.rowTargets
    rows.forEach((row, index) => {
      row.querySelector('[data-bulk-student-rows-target="number"]').textContent =
        this.numberFormatValue.replace("%{number}", this.startNumberValue + index)
      row.querySelector('[data-bulk-student-rows-target="name"]').id = `bulk_student_name_${index}`
      row.querySelector("label").htmlFor = `bulk_student_name_${index}`
      row.querySelector('[data-bulk-student-rows-target="up"]').disabled = index === 0
      row.querySelector('[data-bulk-student-rows-target="down"]').disabled = index === rows.length - 1
    })
    this.submitTarget.disabled = rows.length === 0 || rows.length > this.capacityValue
  }
}
