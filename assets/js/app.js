// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import {Notyf} from "notyf"
import {BrowserCheckout} from "./browser_checkout"
import {RemoteCheckout} from "./remote_checkout"
import {StoreReadiness} from "./location"
import {LocationPicker} from "./location_picker"
import {DeliveryCountdown, DeliveryDestination, RiderDeliveryTracking} from "./delivery_tracking"
import topbar from "../vendor/topbar"

let csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
let liveSocket = new LiveSocket("/live", Socket, {
  hooks: {
    LocationPicker,
    StoreReadiness,
    DeliveryCountdown,
    DeliveryDestination,
    RiderDeliveryTracking,
    RemoteCheckout,
    BrowserCheckout,
    ProductImage: {
      mounted() {
        this.onImageError = event => {
          if (event.target.tagName === "IMG") event.target.hidden = true
        }
        this.el.addEventListener("error", this.onImageError, true)
        this.updated()
      },
      updated() {
        const img = this.el.querySelector("img")
        if (img) img.hidden = img.complete && img.naturalWidth === 0
      },
      destroyed() {
        this.el.removeEventListener("error", this.onImageError, true)
      }
    }
  },
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken}
})

// Show progress bar on live navigation and form submits
topbar.config({barColors: {0: "#29d"}, shadowColor: "rgba(0, 0, 0, .3)"})
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket


const cartAlerts = new Notyf({duration: 0, dismissible: true, position: {x: "right", y: "top"}})
window.addEventListener("phx:cart-notification", ({detail}) => {
  // Notyf renders HTML; encode messages before handing them to the library.
  const text = document.createElement("span")
  text.textContent = detail.message
  cartAlerts.open({type: detail.type === "success" ? "success" : "error", message: text.innerHTML})
})
