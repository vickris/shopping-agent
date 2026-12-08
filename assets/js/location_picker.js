import L from "leaflet"

const point = p => ({latitude: Number(p.latitude), longitude: Number(p.longitude), accuracy: Number(p.accuracy || 0)})
export const validPoint = p => p && Number.isFinite(p.latitude) && Number.isFinite(p.longitude) &&
  p.latitude >= -90 && p.latitude <= 90 && p.longitude >= -180 && p.longitude <= 180 &&
  Number.isFinite(p.accuracy) && p.accuracy >= 0 && p.accuracy <= 100000

const sameLocation = (a, b) => a?.coordinates && b?.coordinates &&
  a.coordinates.latitude === b.coordinates.latitude && a.coordinates.longitude === b.coordinates.longitude
const browserLocationKey = "deal-agent:location:v2:browser"
const readStoredLocation = key => {
  try { return JSON.parse(localStorage.getItem(key) || "null") } catch { return null }
}

export const LocationPicker = {
  mounted() {
    this.dead = false
    this.intent = 0
    this.status = this.el.querySelector("[data-location-progress]")
    this.confirm = this.el.querySelector("[data-confirm-location]")
    this.searchButton = this.el.querySelector("[data-search-button]")
    this.results = this.el.querySelector("[data-search-results]")
    this.query = this.el.querySelector("[data-location-query]")
    this.sequence = 0
    this.activeOption = -1
    this.dismissSuggestions = () => {
      clearTimeout(this.suggestionTimer)
      this.sequence++
      this.results.hidden = true
      this.query.setAttribute("aria-expanded", "false")
      this.query.removeAttribute("aria-activedescendant")
      this.activeOption = -1
    }
    this.typing = () => {
      this.dismissSuggestions()
      this.submittedQuery = null
      this.intent++
      this.gpsPending = false
      this.el.querySelector("[data-use-location]").disabled = !!this.saving
      const query = this.query.value.trim(), request_id = this.sequence
      if (this.saving || this.el.dataset.autocomplete !== "true" || query.length < 3) return
      this.suggestionTimer = setTimeout(() => {
        this.status.textContent = "Finding suggestions…"
        this.pushEvent("suggest-location", {location_query: query, request_id})
      }, 450)
    }
    this.keys = event => {
      const options = [...this.results.children]
      if (event.key === "Escape" && !this.results.hidden) { event.preventDefault(); event.stopPropagation(); this.dismissSuggestions(); return }
      if (this.results.hidden || options.length === 0) return
      if (event.key === "ArrowDown" || event.key === "ArrowUp") {
        event.preventDefault()
        this.activeOption = this.activeOption < 0 ? (event.key === "ArrowDown" ? 0 : options.length - 1) : (this.activeOption + (event.key === "ArrowDown" ? 1 : -1) + options.length) % options.length
        options.forEach((option, index) => option.setAttribute("aria-selected", String(index === this.activeOption)))
        this.query.setAttribute("aria-activedescendant", options[this.activeOption].id)
        options[this.activeOption].scrollIntoView?.({block: "nearest"})
      } else if (event.key === "Enter" && this.activeOption >= 0) {
        event.preventDefault()
        options[this.activeOption].click()
      }
    }
    this.blur = event => { if (!this.results.contains(event.relatedTarget)) this.dismissSuggestions() }
    this.open = () => this.openMap()
    this.search = event => {
      event.preventDefault()
      if (this.saving) return
      const query = this.el.querySelector("[data-location-query]").value.trim()
      if (query.length < 3) { this.status.textContent = "Enter an area or landmark with at least three characters."; return }
      this.dismissSuggestions()
      this.submittedQuery = query
      this.searchButton.disabled = true
      this.status.textContent = "Searching places…"
      this.pushEvent("search-location", {location_query: query})
    }
    this.gps = () => {
      if (this.saving) return
      const intent = ++this.intent
      this.gpsPending = true
      this.confirm.disabled = true
      if (!navigator.geolocation) { this.gpsPending = false; this.confirm.disabled = !validPoint(this.draft); this.status.textContent = "Location access is unavailable. Search for a place or choose a map pin."; return }
      this.status.textContent = "Finding your current location…"
      this.el.querySelector("[data-use-location]").disabled = true
      navigator.geolocation.getCurrentPosition(position => {
        if (this.dead) return
        this.el.querySelector("[data-use-location]").disabled = !!this.saving
        if (intent !== this.intent || this.saving) return
        this.gpsPending = false
        const p = point(position.coords)
        if (!validPoint(p)) { this.confirm.disabled = !validPoint(this.draft); this.status.textContent = "Your location could not be read. Choose a map pin instead."; return }
        this.map?.setView([p.latitude, p.longitude], 17, {animate: false})
        this.choose(p, "Current location")
        this.status.textContent = "Check the pin and adjust it to your delivery entrance, then confirm."
      }, () => {
        if (this.dead) return
        this.el.querySelector("[data-use-location]").disabled = !!this.saving
        if (intent !== this.intent || this.saving) return
        this.gpsPending = false
        this.confirm.disabled = !validPoint(this.draft)
        this.status.textContent = "Location access was unavailable. Search for an area or choose a pin on the map."
      }, {enableHighAccuracy: true, timeout: 15000, maximumAge: 60000})
    }
    this.centre = () => {
      if (!this.map || this.saving) return
      const p = this.map.getCenter()
      this.choose({latitude: p.lat, longitude: p.lng, accuracy: 0}, this.nearbyLabel || "Pinned location")
    }
    this.submit = () => {
      if (!validPoint(this.draft) || this.saving || this.gpsPending) return
      const coordinates = {...this.draft}, label = this.label
      this.pendingLocation = {coordinates, label}
      this.setSaving(true)
      this.status.textContent = "Saving your location…"
      this.pushEvent("confirm-location", {coordinates, location_label: label}, reply => {
        if (this.dead) return
        this.pendingLocation = null
        this.setSaving(false)
        if (reply.accepted) {
          this.confirmed = {coordinates, label}
          this.rememberLocation(this.confirmed)
          this.status.textContent = "Location selected. Finding stores near you…"
          if (reply.changed !== false) window.dispatchEvent(new CustomEvent("store-location-started"))
          document.querySelector("[data-close-location]")?.click()
        } else {
          this.status.textContent = reply.message || "Your location could not be saved. Try again."
          this.confirm.disabled = false
        }
      })
    }
    this.el.addEventListener("location-picker:open", this.open)
    this.el.querySelector("[data-location-search]").addEventListener("submit", this.search)
    this.el.querySelector("[data-use-location]").addEventListener("click", this.gps)
    this.el.querySelector("[data-use-map-centre]").addEventListener("click", this.centre)
    this.confirm.addEventListener("click", this.submit)
    this.query.addEventListener("input", this.typing)
    this.query.addEventListener("keydown", this.keys)
    this.query.addEventListener("blur", this.blur)
    this.handleEvent("location-picker:results", reply => {
      if (this.submittedQuery && this.query.value.trim() === this.submittedQuery) this.showResults(reply)
    })
    this.handleEvent("location-picker:suggestions", reply => {
      if (reply.request_id === this.sequence) this.showResults(reply)
    })
    this.handleEvent("location-picker:state", ({location}) => {
      this.confirmed = location
      if (location) this.rememberLocation(location)
      if (this.map && this.intent === this.openIntent) { this.restore(); this.openIntent = this.intent }
    })
    this.handleEvent("location-picker:stores", ({location}) => {
      const active = this.pendingLocation || this.restoringSnapshot || this.confirmed
      if (!location || !active || !sameLocation(location, active)) return
      this.confirmed = location
      this.rememberLocation(location)
    })
    this.restoreSavedLocation()
  },
  rememberLocation(location) {
    try {
      const key = this.el.dataset.locationStorageKey || browserLocationKey
      let previous = null
      try { previous = JSON.parse(localStorage.getItem(key) || "null") } catch {}
      const stores = {...(sameLocation(previous, location) ? previous.stores : {}), ...location.stores}
      localStorage.setItem(key, JSON.stringify({...location, stores}))
    } catch {} // Storage may be unavailable; the current session still works.
  },
  restoreSavedLocation() {
    if (this.restoringLocation) return
    try {
      const key = this.el.dataset.locationStorageKey || browserLocationKey
      const server = this.el.dataset.currentLocation
      const cached = readStoredLocation(key) ||
        readStoredLocation(this.el.dataset.legacyLocationStorageKey || "deal-agent:location:v1:guest") ||
        readStoredLocation("deal-agent:location:v1:guest")
      if (!cached && !server) return
      const saved = server ? JSON.parse(server) : cached
      if (sameLocation(saved, cached)) saved.stores = {...cached.stores, ...saved.stores}
      if (!validPoint(saved.coordinates) || typeof saved.label !== "string" || !saved.label.trim() || saved.label.length > 200) {
        localStorage.removeItem(key)
        return
      }
      this.restoringLocation = true
      this.restoringSnapshot = saved
      this.pushEvent("restore-location", {coordinates: saved.coordinates, location_label: saved.label, stores: saved.stores || {}}, reply => {
        this.restoringLocation = false
        this.restoringSnapshot = null
        if (this.dead || !reply.accepted) return
        this.confirmed = reply.location
        this.rememberLocation(reply.location)
        if (this.map && this.intent === this.openIntent) { this.restore(); this.openIntent = this.intent }
      })
    } catch {} // Ignore malformed or blocked browser storage.
  },
  reconnected() { this.restoringLocation = false; this.restoreSavedLocation() },
  openMap() {
    if (!this.map) {
      this.map = L.map(this.el.querySelector("[data-location-map]"), {scrollWheelZoom: false, maxZoom: 19}).setView([-1.2864, 36.8172], 12)
      L.tileLayer(this.el.dataset.tileUrl, {maxZoom: 19,
        attribution: '&copy; <a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener noreferrer">OpenStreetMap</a> contributors'
      }).on("tileerror", () => { this.status.textContent = "Some map tiles could not load. Search or use your current location to continue." }).addTo(this.map)
      this.map.on("dragend", this.centre)
      this.map.on("click", ({latlng}) => {
        this.map.panTo(latlng, {animate: false})
        this.centre()
      })
      this.resize = new ResizeObserver(() => this.map?.invalidateSize({pan: false}))
      this.resize.observe(this.el.querySelector("[data-location-map]"))
    }
    this.el.querySelector("[data-map-placeholder]").hidden = true
    this.el.querySelector("[data-map-pin]").hidden = false
    this.el.querySelector("[data-use-map-centre]").hidden = false
    this.map.invalidateSize({pan: false})
    this.restore()
    this.openIntent = this.intent
  },
  restore() {
    this.dismissSuggestions()
    this.submittedQuery = null
    this.intent++
    this.gpsPending = false
    this.nearbyLabel = this.confirmed?.label ? `Near ${this.confirmed.label}`.slice(0, 200) : null
    this.el.querySelector("[data-use-location]").disabled = false
    this.results.hidden = true
    this.searchButton.disabled = false
    this.status.textContent = "Search for an area or landmark, or move the pin to your entrance."
    if (this.confirmed) {
      const p = point(this.confirmed.coordinates)
      this.map?.setView([p.latitude, p.longitude], 16, {animate: false})
      this.choose(p, this.confirmed.label)
    } else {
      this.draft = null
      this.label = null
      this.confirm.disabled = true
      this.el.querySelector("[data-selected-address]").textContent = "Choose a place to continue"
    }
  },
  choose(p, label) {
    if (!validPoint(p) || this.saving) return
    this.intent++
    this.gpsPending = false
    this.dismissSuggestions()
    this.submittedQuery = null
    this.draft = p
    this.label = label.slice(0, 200)
    this.el.querySelector("[data-selected-address]").textContent = this.label
    this.confirm.disabled = false
    this.status.textContent = "Check the pin, then choose Use this location."
  },
  setSaving(saving) {
    this.saving = saving
    this.query.disabled = saving
    this.confirm.disabled = saving || !validPoint(this.draft)
    this.searchButton.disabled = saving
    this.el.querySelector("[data-use-location]").disabled = saving
    for (const control of ["dragging", "keyboard", "doubleClickZoom", "touchZoom", "boxZoom"]) {
      this.map?.[control]?.[saving ? "disable" : "enable"]()
    }
  },
  showResults({places = [], error}) {
    if (this.saving) return
    this.searchButton.disabled = false
    this.results.replaceChildren()
    this.query.setAttribute("aria-expanded", "false")
    if (error) { this.status.textContent = error; this.results.hidden = true; return }
    this.results.hidden = places.length === 0
    this.status.textContent = places.length ? "Choose a place, then adjust the map pin if needed." : "No matching places. Try another landmark or choose a pin on the map."
    this.query.setAttribute("aria-expanded", String(places.length > 0 && !error))
    this.query.removeAttribute("aria-activedescendant")
    this.activeOption = -1
    for (const [index, place] of places.entries()) {
      const button = document.createElement("button")
      button.type = "button"
      button.tabIndex = -1
      button.id = `location-option-${index}`
      button.setAttribute("role", "option")
      button.setAttribute("aria-selected", "false")
      button.textContent = place.label
      button.addEventListener("click", () => {
        if (this.saving) return
        const p = point({...place, accuracy: 0})
        if (!validPoint(p)) return
        this.nearbyLabel = `Near ${place.label}`.slice(0, 200)
        this.map?.setView([p.latitude, p.longitude], 16, {animate: false})
        this.query.value = place.label
        this.choose(p, place.label)
        this.results.hidden = true
        this.confirm.focus()
      })
      this.results.appendChild(button)
    }
  },
  destroyed() {
    this.dead = true
    this.dismissSuggestions()
    this.query.removeEventListener("input", this.typing)
    this.query.removeEventListener("keydown", this.keys)
    this.query.removeEventListener("blur", this.blur)
    this.resize?.disconnect()
    this.map?.remove()
    this.map = null
    this.el.removeEventListener("location-picker:open", this.open)
    this.el.querySelector("[data-location-search]").removeEventListener("submit", this.search)
    this.el.querySelector("[data-use-location]").removeEventListener("click", this.gps)
    this.el.querySelector("[data-use-map-centre]").removeEventListener("click", this.centre)
    this.confirm.removeEventListener("click", this.submit)
  }
}
