import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["dialog", "frame", "loading", "error", "content", "list", "pastList", "excludedList",
    "emptyCurrent", "emptyExcluded", "draft", "save"]

  connect() {
    this.desktopQuery = window.matchMedia("(min-width: 768px)")
    this.desktopQuery.addEventListener("change", this.syncBreakpoint)
  }

  disconnect() {
    this.desktopQuery.removeEventListener("change", this.syncBreakpoint)
    this.stopSortable()
    this.restorePageScroll()
  }

  notePointer({ pointerType, target }) {
    if (pointerType === "mouse" && target.closest(".order-modal-moves")) return

    this.contentTarget.toggleAttribute("data-order-mouse-input", pointerType === "mouse")
  }

  open() {
    if (this.dialogTarget.open) return

    this.frameTarget.replaceChildren()
    this.loadingTarget.hidden = false
    this.errorTarget.hidden = true
    this.lockPageScroll()
    this.dialogTarget.showModal()
    this.frameTarget.src = this.frameTarget.dataset.url
  }

  close() {
    if (!this.submission) this.dismiss()
  }

  closeOnBackdrop(event) {
    if (event.target === this.dialogTarget) this.close()
  }

  beforeCache() {
    this.dismiss()
  }

  dismiss() {
    if (!this.dialogTarget.open) return

    this.stopSortable()
    this.submission = null
    this.rankedCurrent = null
    this.dialogTarget.removeAttribute("aria-busy")
    this.dialogTarget.close()
    this.frameTarget.removeAttribute("src")
    this.frameTarget.replaceChildren()
    this.restorePageScroll()

    const trigger = this.element.querySelector("#my-groups-manage") || this.element.querySelector("#my-groups-title")
    trigger?.focus({ preventScroll: true })
  }

  contentTargetConnected(content) {
    if (!this.dialogTarget.open) return

    this.submission = null
    this.dialogTarget.removeAttribute("aria-busy")
    this.loadingTarget.hidden = true
    this.stopSortable()

    if (content.dataset.result === "saved") {
      this.dismiss()
      return
    }

    this.rankedCurrent = Array.from(content.querySelectorAll("[data-membership-id]"))
      .sort((first, second) => Number(first.dataset.orderRank) - Number(second.dataset.orderRank))
    this.savedDraft = this.draftState()
    this.syncDraft()
    content.querySelector("[role='alert']")?.focus({ preventScroll: true })
    this.syncBreakpoint()
  }

  guardSubmit(event) {
    if (this.submission || this.dragOrder || this.saveTarget.disabled) event.preventDefault()
  }

  startSubmit({ target: form }) {
    if (!(form instanceof HTMLFormElement)) return

    this.submission = true
    this.errorTarget.hidden = true
    this.dialogTarget.querySelector("[autofocus]").focus({ preventScroll: true })
    this.contentTarget.inert = true
    this.dialogTarget.setAttribute("aria-busy", "true")
  }

  checkResponse(event) {
    if (event.target === this.frameTarget) {
      if (!this.dialogTarget.open) event.preventDefault()
      return
    }

    const { fetchResponse } = event.detail
    if (!fetchResponse.redirected && !fetchResponse.contentType?.includes("text/vnd.turbo-stream.html")) this.requestFailed(event)
  }

  frameMissing(event) {
    const { response, visit } = event.detail
    if (response.redirected) {
      event.preventDefault()
      visit(response)
    } else {
      this.requestFailed(event)
    }
  }

  requestFailed(event) {
    event.preventDefault()
    if (!this.dialogTarget.open) return

    const mutation = !!this.submission
    this.submission = null
    this.dialogTarget.removeAttribute("aria-busy")
    if (this.hasContentTarget) this.contentTarget.inert = false
    this.loadingTarget.hidden = true
    this.errorTarget.textContent = mutation ? this.errorTarget.dataset.mutationMessage : this.errorTarget.dataset.loadMessage
    this.errorTarget.hidden = false
    this.errorTarget.focus({ preventScroll: true })
  }

  syncBreakpoint = async () => {
    if (!this.hasListTarget) return

    if (!this.desktopQuery.matches) {
      const previous = this.dragOrder
      this.stopSortable()
      if (previous) this.applyOrder(previous)
      return
    }

    if (this.sortable || this.rankedCurrent.length < 2) return

    const list = this.listTarget
    const { default: Sortable } = await import("sortablejs").catch(() => ({}))
    if (!Sortable || !this.element.isConnected || !this.dialogTarget.open || !this.desktopQuery.matches || this.sortable ||
        !this.hasListTarget || this.listTarget !== list) return

    this.sortable = Sortable.create(list, {
      animation: 120,
      forceFallback: true,
      chosenClass: "cursor-grabbing!",
      fallbackClass: "group-membership-drag-preview",
      ghostClass: "opacity-40",
      draggable: "[data-sortable]",
      filter: event => this.submission || event.target.closest("button") ||
        event.type === "touchstart" || (event.pointerType && event.pointerType !== "mouse") ||
        !this.contentTarget.hasAttribute("data-order-mouse-input"),
      preventOnFilter: false,
      onStart: () => {
        this.dragOrder = this.order()
        this.saveTarget.disabled = true
      },
      onEnd: ({ originalEvent }) => this.endDrag(originalEvent)
    })
    this.syncDraft()
  }

  stopSortable() {
    this.dragOrder = null
    this.sortable?.destroy()
    this.sortable = null
    if (this.hasContentTarget) this.contentTarget.removeAttribute("data-drag-ready")
  }

  endDrag(event) {
    const previous = this.dragOrder
    this.dragOrder = null
    if (!previous) return

    const dropped = event && ["mouseup", "pointerup"].includes(event.type)
    const target = dropped ? document.elementFromPoint(event.clientX, event.clientY) : null
    if (this.listTarget.contains(target)) this.rememberVisibleOrder()
    else this.applyOrder(previous)
  }

  move({ currentTarget: button, params: { offset } }) {
    if (this.submission || this.dragOrder) return

    const card = button.closest("[data-membership-id]")
    const cards = this.cards()
    const neighbor = cards[cards.indexOf(card) + offset]
    if (!neighbor) return

    if (offset < 0) neighbor.before(card)
    else neighbor.after(card)
    this.rememberVisibleOrder()

    const focusButton = button.disabled ? card.querySelector("[data-membership-order-direction]:enabled") : button
    focusButton?.focus()
  }

  toggleExclusion({ currentTarget: button }) {
    if (this.submission || this.dragOrder) return

    const card = button.closest("[data-managed-group-id]")
    const excluding = button.hasAttribute("data-exclude-group")

    if (!excluding && card.dataset.membershipId) {
      const next = this.rankedCurrent.slice(this.rankedCurrent.indexOf(card) + 1)
        .find(candidate => candidate.parentElement === this.listTarget)
      this.listTarget.insertBefore(card, next || null)
    } else {
      const list = excluding ? this.excludedListTarget : this.pastListTarget
      const next = Array.from(list.children).find(candidate => Number(candidate.dataset.orderRank) > Number(card.dataset.orderRank))
      list.insertBefore(card, next || null)
    }

    card.toggleAttribute("data-sortable", !excluding && !!card.dataset.membershipId)
    const moves = card.querySelector("[data-membership-order-moves]")
    if (moves) moves.hidden = excluding

    const nextButton = card.querySelector(excluding ? "[data-restore-group]" : "[data-exclude-group]")
    button.hidden = true
    nextButton.hidden = false
    this.syncDraft()
    nextButton.focus()
  }

  rememberVisibleOrder() {
    // Keep excluded memberships in their slots while replacing the visible order.
    const visible = this.cards()
    this.rankedCurrent = this.rankedCurrent.map(card => card.parentElement === this.listTarget ? visible.shift() : card)
    this.syncDraft()
  }

  syncDraft() {
    const cards = this.cards()
    cards.forEach((card, index) => {
      card.querySelector("[data-membership-order-direction='up']").disabled = index === 0
      card.querySelector("[data-membership-order-direction='down']").disabled = index === cards.length - 1
    })
    this.emptyCurrentTarget.hidden = cards.length > 0
    this.emptyExcludedTarget.hidden = this.excludedListTarget.childElementCount > 0
    if (this.hasPastListTarget) this.pastListTarget.closest("[data-past-groups]").hidden = !this.pastListTarget.childElementCount
    this.sortable?.option("disabled", cards.length < 2)
    this.contentTarget.toggleAttribute("data-drag-ready", !!this.sortable && cards.length > 1)
    this.draftTarget.value = JSON.stringify(this.draftState())
    this.saveTarget.disabled = this.draftTarget.value === JSON.stringify(this.savedDraft)
  }

  draftState() {
    const excluded = Array.from(this.excludedListTarget.children, card => card.dataset.managedGroupId)
    return {
      membership_ids: this.rankedCurrent.map(card => card.dataset.membershipId),
      excluded_group_ids: excluded.sort()
    }
  }

  cards() {
    return Array.from(this.listTarget.querySelectorAll(":scope > [data-membership-id]:not(.group-membership-drag-preview)"))
  }

  order() {
    return this.cards().map(card => card.dataset.membershipId)
  }

  applyOrder(ids) {
    const cards = new Map(this.cards().map(card => [card.dataset.membershipId, card]))
    for (const id of ids) this.listTarget.append(cards.get(id))
    this.syncDraft()
  }

  lockPageScroll() {
    const { body } = document
    const { scrollX, scrollY } = window
    const { position, top, left, width, overflow } = body.style
    this.scrollLock = { body, scrollX, scrollY, style: { position, top, left, width, overflow } }

    Object.assign(body.style, { position: "fixed", top: `${-scrollY}px`, left: `${-scrollX}px`, width: "100%", overflow: "hidden" })
    this.updateViewport()
    window.visualViewport?.addEventListener("resize", this.updateViewport)
    window.visualViewport?.addEventListener("scroll", this.updateViewport)
  }

  restorePageScroll() {
    if (!this.scrollLock) return

    window.visualViewport?.removeEventListener("resize", this.updateViewport)
    window.visualViewport?.removeEventListener("scroll", this.updateViewport)
    const { body, scrollX, scrollY, style } = this.scrollLock
    this.scrollLock = null
    Object.assign(body.style, style)
    if (document.body === body) window.scrollTo({ left: scrollX, top: scrollY, behavior: "instant" })
  }

  updateViewport = () => {
    const viewport = window.visualViewport
    if (!viewport) return

    const { style } = this.dialogTarget
    style.setProperty("--group-membership-modal-top", `${viewport.offsetTop}px`)
    style.setProperty("--group-membership-modal-height", `${viewport.height}px`)
  }
}
