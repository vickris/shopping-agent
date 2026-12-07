// Resolve once on entry, then only on an explicit refresh. Never persist coordinates.
export const BrowserLocation = {
  mounted() {
    this.alive = true
    this.requesting = false
    this.requestLocation = () => {
      if (this.requesting) return
      window.dispatchEvent(new CustomEvent("store-location-started"))
      const button = this.el.querySelector("[data-use-location]")
      if (!window.isSecureContext || !navigator.geolocation) {
        this.pushEvent("location-error", {reason: "unsupported"})
        return
      }
      this.requesting = true
      button.disabled = true
      this.el.querySelector("[data-location-progress]").textContent = "Finding your location…"
      const finish = () => {
        this.requesting = false
        button.disabled = false
        this.el.querySelector("[data-location-progress]").textContent = ""
      }
      navigator.geolocation.getCurrentPosition(position => {
        if (!this.alive) return
        const {latitude, longitude, accuracy} = position.coords
        this.pushEvent("location-detected", {latitude, longitude, accuracy}, finish)
      }, error => {
        if (!this.alive) return
        finish()
        this.pushEvent("location-error", {reason: error.code === 1 ? "denied" : error.code === 3 ? "timeout" : "unavailable"})
      }, {enableHighAccuracy: true, timeout: 15000, maximumAge: 60000})
    }
    this.el.querySelector("[data-use-location]").addEventListener("click", this.requestLocation)
    if (this.el.hasAttribute("data-auto-location")) this.requestLocation()
  },
  destroyed() {
    this.alive = false
    this.el.querySelector("[data-use-location]")?.removeEventListener("click", this.requestLocation)
  }
}


// The estimate is a clock, not a readiness signal: only a store confirmation unlocks nearby shopping.
export const StoreReadiness = {
  mounted() {
    // Initial estimate: first live confirmation ~30s plus the browser's 15s location budget.
    // One Nairobi sample (2026-12-07); confirmation, not this estimate, determines readiness.
    this.estimateMs = Number(this.el.dataset.estimateSeconds || 45) * 1000
    this.deadline = Date.now() + this.estimateMs
    this.restart = () => {
      this.deadline = Date.now() + this.estimateMs
      this.refreshing = true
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
    const title = waiting ? "Locating stores" : state === "ready" ? "Ready to shop" : "You can start shopping"
    const detail = waiting
      ? seconds > 0
        ? "Estimated time until the first supermarket is ready."
        : "Taking a little longer. Waiting for a supermarket to confirm your location."
      : state === "ready"
        ? "A supermarket is located. Add your shopping list in chat."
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
