// Keep live store confirmations distinct from remembered store preferences and reference prices.
export const StoreReadiness = {
  mounted() {
    // Initial estimate: first live confirmation ~30s plus the browser's 15s location budget.
    // One Nairobi sample (2026-12-07); confirmation, not this estimate, determines readiness.
    this.estimateMs = Number(this.el.dataset.estimateSeconds || 45) * 1000
    this.deadline = Date.now() + this.estimateMs
    this.restart = () => {
      this.deadline = Date.now() + this.estimateMs
      this.refreshing = this.el.dataset.state !== "ready"
      this.renderReadiness()
    }
    window.addEventListener("store-location-started", this.restart)
    this.timer = setInterval(() => this.renderReadiness(), 250)
    this.renderReadiness()
  },
  updated() {
    this.refreshing = false
    this.renderReadiness()
  },
  renderReadiness() {
    const state = this.refreshing ? "locating" : this.el.dataset.state
    const seconds = Math.max(0, Math.ceil((this.deadline - Date.now()) / 1000))
    const waiting = state === "locating"
    const title = waiting ? "Locating stores" : state === "remembered" ? "Using your saved stores" : state === "ready" ? "Ready to shop" : state === "choose_location" ? "Choose your location" : "You can start shopping"
    const detail = waiting
      ? seconds > 0
        ? "Estimated time until the first supermarket is ready."
        : "Taking a little longer. Waiting for a supermarket to confirm your location."
      : state === "remembered"
        ? "Your previous store choices are restored. Compare reference prices; delivery and stock are unconfirmed."
      : state === "ready"
        ? "A supermarket is located. Add your shopping list in chat."
        : state === "choose_location"
          ? "Set your delivery pin to find nearby stores. You can compare catalogue prices meanwhile."
          : "Compare catalogue prices. You can retry in Location settings."
    const clock = this.el.querySelector("[data-readiness-countdown]")
    clock.hidden = !waiting
    const time = `${String(Math.floor(seconds / 60)).padStart(2, "0")}:${String(seconds % 60).padStart(2, "0")}`
    if (clock.textContent !== time) clock.textContent = time
    const titleNode = this.el.querySelector("[data-readiness-title]")
    const detailNode = this.el.querySelector("[data-readiness-detail]")
    if (titleNode.textContent !== title) titleNode.textContent = title
    if (detailNode.textContent !== detail) detailNode.textContent = detail
    this.el.querySelector("[data-readiness-icon]").hidden = !waiting
    this.el.dataset.waiting = String(waiting)
    const busy = this.el.dataset.busy === "true"
    const input = document.querySelector("#chat_message")
    const button = document.querySelector("#chat-form button[type=submit]")
    if (input) input.disabled = waiting || busy
    if (button) button.disabled = waiting || busy
  },
  destroyed() {
    clearInterval(this.timer)
    window.removeEventListener("store-location-started", this.restart)
  }
}
