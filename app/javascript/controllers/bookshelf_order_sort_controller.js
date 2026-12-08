import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["list", "orderedId", "save"]

  connect() {
    this.savedOrder = this.orderedIdTargets.map(input => input.value)
    this.desktopQuery = window.matchMedia("(min-width: 768px)")
    this.desktopQuery.addEventListener("change", this.syncBreakpoint)
    this.syncBreakpoint()
  }

  disconnect() {
    this.desktopQuery?.removeEventListener("change", this.syncBreakpoint)
    this.stopSortable()
  }

  notePointer({ pointerType, target }) {
    if (pointerType === "mouse" && target.closest(".order-modal-moves")) return

    this.element.toggleAttribute("data-order-mouse-input", pointerType === "mouse")
  }

  syncBreakpoint = async () => {
    if (!this.desktopQuery.matches) {
      this.stopSortable()
      return
    }
    if (this.sortable || this.savedOrder.length < 2) return

    // Keep the buttons usable even when the desktop drag library cannot load.
    const { default: Sortable } = await import("sortablejs").catch(() => ({}))
    if (!Sortable || !this.element.isConnected || !this.desktopQuery.matches || this.sortable) return

    this.sortable = Sortable.create(this.listTarget, {
      animation: 120,
      forceFallback: true,
      ghostClass: "opacity-40",
      draggable: "[data-bookshelf-order-movable]",
      dataIdAttr: "data-bookshelf-order-row",
      filter: (event) => this.element.hasAttribute("aria-busy") ||
        !!event.target.closest("button") ||
        event.type === "touchstart" || (event.pointerType && event.pointerType !== "mouse") ||
        !this.element.hasAttribute("data-order-mouse-input"),
      preventOnFilter: false,
      onMove: ({ related }) => !related.hasAttribute("data-bookshelf-order-fixed"),
      onStart: () => this.startDrag(),
      onEnd: (event) => this.endDrag(event)
    })
    this.element.setAttribute("data-bookshelf-order-drag-ready", "")
  }

  stopSortable() {
    if (!this.sortable) return

    const previous = this.finishDrag()
    this.sortable.destroy()
    this.sortable = null
    this.element.removeAttribute("data-bookshelf-order-drag-ready")
    if (previous && this.hasListTarget) this.restoreOrder(previous)
  }

  startDrag() {
    this.dragOrder = this.orderedIdTargets.map(input => input.value)
    this.element.setAttribute("data-bookshelf-order-dragging", "")
  }

  finishDrag() {
    const previous = this.dragOrder
    this.dragOrder = null
    this.element.removeAttribute("data-bookshelf-order-dragging")
    return previous
  }

  endDrag({ originalEvent }) {
    const previous = this.finishDrag()
    if (!previous) return

    const fixed = this.listTarget.querySelector("[data-bookshelf-order-fixed]")
    if (fixed && fixed !== this.listTarget.firstElementChild) this.listTarget.prepend(fixed)

    const dropped = originalEvent && ["mouseup", "pointerup"].includes(originalEvent.type)
    const dropTarget = dropped ? document.elementFromPoint(originalEvent.clientX, originalEvent.clientY) : null
    if (!this.listTarget.contains(dropTarget) || dropTarget.closest("[data-bookshelf-order-fixed]")) {
      this.restoreOrder(previous)
      return
    }

    this.syncOrder()
  }

  move({ currentTarget: button, params: { offset } }) {
    if (this.dragOrder || this.element.hasAttribute("aria-busy")) return

    const row = button.closest("[data-bookshelf-order-movable]")
    const rows = this.rows()
    const neighbor = rows[rows.indexOf(row) + offset]
    if (!neighbor) return

    if (offset < 0) neighbor.before(row)
    else neighbor.after(row)
    this.syncOrder()
    const focusButton = button.disabled ? row.querySelector("button:enabled") : button
    focusButton?.focus()
  }

  resetOrder() {
    this.element.removeAttribute("data-order-mouse-input")
    if (this.dragOrder) {
      this.stopSortable()
      this.syncBreakpoint()
    }
    this.restoreOrder(this.savedOrder)
    this.syncOrder()
  }

  syncOrder() {
    const rows = this.rows()
    const inputs = this.orderedIdTargets
    rows.forEach((row, index) => {
      row.querySelector('[data-bookshelf-order-direction="up"]').disabled = index === 0
      row.querySelector('[data-bookshelf-order-direction="down"]').disabled = index === rows.length - 1
      inputs[index].value = row.dataset.bookshelfOrderRow
    })
    this.saveTarget.disabled = inputs.every((input, index) => input.value === this.savedOrder[index])
  }

  rows() {
    return Array.from(this.listTarget.querySelectorAll(":scope > [data-bookshelf-order-movable]"))
  }

  restoreOrder(ids) {
    for (const id of ids) {
      const row = this.listTarget.querySelector(`[data-bookshelf-order-row="${id}"]`)
      if (row) this.listTarget.append(row)
    }
  }
}
