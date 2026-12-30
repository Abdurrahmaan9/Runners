import "phoenix_html"
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"

const Hooks = {}

Hooks.Reveal = {
  mounted() {
    this.media = window.matchMedia("(prefers-reduced-motion: reduce)")
    this.onMotionChange = () => this.syncMotion()
    this.media.addEventListener("change", this.onMotionChange)
    this.syncMotion()
  },
  destroyed() {
    this.stopObserving()
    if (this.media) {
      this.media.removeEventListener("change", this.onMotionChange)
    }
  },
  syncMotion() {
    if (this.media.matches) {
      this.stopObserving()
      this.el.classList.remove("reveal-pending")
      this.el.classList.add("is-visible")
      return
    }

    this.el.classList.add("reveal-pending")
    this.observer = new IntersectionObserver(
      (entries) => {
        entries.forEach((entry) => {
          if (entry.isIntersecting) {
            entry.target.classList.add("is-visible")
            this.stopObserving()
          }
        })
      },
      {threshold: 0.16}
    )
    this.observer.observe(this.el)
  },
  stopObserving() {
    if (this.observer) {
      this.observer.disconnect()
      this.observer = null
    }
  }
}

const csrfToken = document
  .querySelector("meta[name='csrf-token']")
  .getAttribute("content")

const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken},
  hooks: Hooks
})

liveSocket.connect()
window.liveSocket = liveSocket
