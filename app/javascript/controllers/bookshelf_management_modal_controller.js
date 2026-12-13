import { Controller } from "@hotwired/stimulus"
import { ModalScrollLock } from "controllers/modal_scroll_lock"

export default class extends Controller {
  static targets = ["menu", "menuTrigger", "editTrigger", "modal", "title", "createPanel", "editPanel", "editForm", "editErrors", "orderModal", "orderList", "orderRecovery"]

  scrollLock = new ModalScrollLock()

  connect() {
    if (!this.hasModalTarget || !this.modalTarget.hasAttribute("data-open-on-connect")) return

    this.modalTarget.removeAttribute("data-open-on-connect")
    this.showModal()
  }

  disconnect() {
    this.scrollLock.release()
  }

  openCreate() {
    this.open("create")
  }

  openEdit() {
    this.open("edit")
  }

  openOrder() {
    this.menuTarget.open = false
    this.showModal(this.orderModalTarget)
  }

  close(event) {
    const dialog = this.activeDialog
    if (!dialog?.open) return

    if (this.hasOrderModalTarget && dialog === this.orderModalTarget) {
      if (this.orderListTarget.hasAttribute("aria-busy") && event?.type !== "turbo:before-cache") return

      this.orderListTarget.querySelector("form").reset()
    }

    const editing = dialog === this.modalTarget && this.hasEditFormTarget && !this.editPanelTarget.classList.contains("hidden")
    if (editing) this.resetEditForm()
    const trigger = editing && this.hasEditTriggerTarget ? this.editTriggerTarget : this.menuTriggerTarget
    this.activeDialog = null
    dialog.close()
    this.scrollLock.release()
    trigger.focus({ preventScroll: true })
  }

  closeMenu() {
    if (!this.menuTarget.open) return

    this.menuTarget.open = false
    this.menuTriggerTarget.focus()
  }

  closeMenuOnOutsideClick(event) {
    if (!this.menuTarget.contains(event.target)) this.menuTarget.open = false
  }

  closeOnBackdrop(event) {
    if (event.target !== this.activeDialog) return

    this.close(event)
  }

  resetEditForm() {
    const form = this.editFormTarget
    form.reset()

    // After failed validation, the form defaults are the submitted values.
    if (form.dataset.savedSettings) {
      for (const [name, value] of Object.entries(JSON.parse(form.dataset.savedSettings))) {
        form.elements.namedItem(`bookshelf[${name}]`).value = value
      }
      if (this.hasEditErrorsTarget) this.editErrorsTarget.remove()
    }
  }

  submitOrder(event) {
    if (this.orderListTarget.hasAttribute("aria-busy") || this.orderListTarget.hasAttribute("data-bookshelf-order-dragging") ||
        event.target.querySelector('button[type="submit"]').disabled) {
      event.preventDefault()
      return
    }

    this.orderListTarget.setAttribute("aria-busy", "true")
  }

  orderListTargetConnected(list) {
    if (!this.hasOrderModalTarget || this.activeDialog !== this.orderModalTarget) return

    if (list.hasAttribute("data-bookshelf-order-saved")) this.close()
    else list.querySelector('[role="alert"]')?.focus()
  }

  checkOrderResponse(event) {
    if (event.detail.fetchResponse.contentType?.includes("text/vnd.turbo-stream.html")) return

    this.recoverOrder(event)
  }

  recoverOrder(event) {
    event.preventDefault()
    this.orderListTarget.removeAttribute("aria-busy")
    this.orderListTarget.hidden = true
    this.orderRecoveryTarget.hidden = false
    if (this.orderModalTarget.open) this.orderRecoveryTarget.querySelector("a").focus()
  }

  open(mode) {
    if (!this.hasModalTarget) return

    this.menuTarget.open = false
    this.showPanel(mode)
    this.showModal()
  }

  showModal(dialog = this.modalTarget) {
    if (this.activeDialog?.open) return

    this.activeDialog = dialog
    this.scrollLock.lock(this.updateViewport)
    dialog.showModal()
  }

  updateViewport = () => {
    const viewport = window.visualViewport
    if (!viewport || !this.activeDialog) return

    const { style } = this.activeDialog
    style.setProperty("--bookshelf-modal-top", `${viewport.offsetTop}px`)
    style.setProperty("--bookshelf-modal-height", `${viewport.height}px`)
  }

  showPanel(mode) {
    const { createTitle, editTitle } = this.titleTarget.dataset
    this.titleTarget.textContent = mode === "edit" ? editTitle : createTitle
    if (this.hasCreatePanelTarget) this.createPanelTarget.classList.toggle("hidden", mode !== "create")
    if (this.hasEditPanelTarget) this.editPanelTarget.classList.toggle("hidden", mode !== "edit")
  }
}
