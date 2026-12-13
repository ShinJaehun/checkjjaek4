export class ModalScrollLock {
  #snapshot = null

  lock(updateViewport) {
    if (this.#snapshot) return

    const { body } = document
    const { scrollX, scrollY, visualViewport } = window
    const { position, top, left, width, overflow } = body.style
    this.#snapshot = { body, scrollX, scrollY, style: { position, top, left, width, overflow }, visualViewport, updateViewport }

    // Keep the page in place while the modal or keyboard is open.
    Object.assign(body.style, { position: "fixed", top: `${-scrollY}px`, left: `${-scrollX}px`, width: "100%", overflow: "hidden" })
    updateViewport()
    visualViewport?.addEventListener("resize", updateViewport)
    visualViewport?.addEventListener("scroll", updateViewport)
  }

  release() {
    if (!this.#snapshot) return

    const { body, scrollX, scrollY, style, visualViewport, updateViewport } = this.#snapshot
    this.#snapshot = null
    visualViewport?.removeEventListener("resize", updateViewport)
    visualViewport?.removeEventListener("scroll", updateViewport)
    Object.assign(body.style, style)
    if (document.body === body) window.scrollTo({ left: scrollX, top: scrollY, behavior: "instant" })
  }
}
