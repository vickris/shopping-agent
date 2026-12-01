export const DeliveryCountdown = {
  mounted() {
    this.updated()
    this.timer = setInterval(() => this.tick(), 1000)
  },
  updated() {
    this.offset = Number(this.el.dataset.now) - Date.now()
    this.tick()
  },
  tick() {
    const now = Date.now() + this.offset
    if (now >= Number(this.el.dataset.stale)) {
      this.el.textContent = 'paused · waiting for a fresh rider location'
      return
    }
    const seconds = Math.max(0, Math.ceil((Number(this.el.dataset.arrival) - now) / 1000))
    this.el.textContent = seconds ? `${Math.floor(seconds / 60)}m ${String(seconds % 60).padStart(2, '0')}s` : 'arriving soon · awaiting delivery confirmation'
  },
  destroyed() { clearInterval(this.timer) },
}

export const DeliveryDestination = {
  mounted() {
    this.button = this.el.querySelector('[data-destination-location]')
    this.status = this.el.querySelector('[data-location-status]')
    this.click = () => {
      if (!navigator.geolocation) { this.status.textContent = 'Location is not supported on this device.'; return }
      this.button.disabled = true
      this.status.textContent = 'Finding your delivery location…'
      navigator.geolocation.getCurrentPosition(position => {
        if (this.dead) return
        this.button.disabled = false
        if (position.coords.accuracy > 200) { this.status.textContent = 'Enable precise location and try again.'; return }
        this.pushEvent('delivery-destination', {latitude: position.coords.latitude, longitude: position.coords.longitude, accuracy: position.coords.accuracy})
        this.status.textContent = 'Location sent. Check the confirmation above.'
      }, () => {
        if (this.dead) return
        this.button.disabled = false
        this.status.textContent = 'Location could not be read. Allow location access at your delivery address, then try again.'
      }, {enableHighAccuracy: true, maximumAge: 0, timeout: 15000})
    }
    this.button.addEventListener('click', this.click)
  },
  destroyed() { this.dead = true; this.button.removeEventListener('click', this.click) },
}

export const RiderDeliveryTracking = {
  mounted() {
    this.button = this.el.querySelector('button')
    this.status = this.el.querySelector('[data-tracking-status]')
    this.last = 0
    this.click = () => {
      if (this.watch != null) { this.stop(); return }
      if (!navigator.geolocation) { this.status.textContent = 'Location is not supported on this device.'; return }
      this.button.textContent = 'Stop sharing delivery location'
      this.status.textContent = 'Sharing location while this page stays open.'
      const onPosition = position => {
        if (this.watch == null || document.hidden || this.dead || Date.now() - this.last < 20000) return
        if (position.coords.accuracy > 200) { this.status.textContent = 'Location is too approximate. Enable precise location.'; return }
        this.last = Date.now()
        this.pushEvent('rider-delivery-location', {latitude: position.coords.latitude, longitude: position.coords.longitude, accuracy: position.coords.accuracy})
        this.status.textContent = 'Delivery location shared. Keep this page open for customer arrival updates.'
      }
      const onError = () => { this.stop(); this.status.textContent = 'Location unavailable. Allow precise location and try again.' }
      const options = {enableHighAccuracy: true, maximumAge: 0, timeout: 20000}
      this.watch = navigator.geolocation.watchPosition(onPosition, onError, options)
      this.poll = setInterval(() => {
        if (this.watch != null && !document.hidden && Date.now() - this.last >= 20000) navigator.geolocation.getCurrentPosition(onPosition, onError, options)
      }, 20000)
    }
    this.visibility = () => { if (document.hidden) this.stop() }
    this.button.addEventListener('click', this.click)
    document.addEventListener('visibilitychange', this.visibility)
  },
  stop() {
    if (this.watch != null) {
      navigator.geolocation.clearWatch(this.watch)
      this.pushEvent('rider-delivery-stop', {})
    }
    this.watch = null
    clearInterval(this.poll)
    this.last = 0
    this.button.textContent = 'Share live delivery location'
    this.status.textContent = 'Location sharing stopped. Customer estimates pause when the last location expires.'
  },
  destroyed() {
    this.dead = true
    this.stop()
    this.button.removeEventListener('click', this.click)
    document.removeEventListener('visibilitychange', this.visibility)
  },
}
