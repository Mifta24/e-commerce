import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["status", "enableButton", "disableButton"]
  static values = { publicKey: String }

  // The connect() method is called when the controller is connected to the DOM. It checks if the browser supports service workers and push notifications, and if the user has granted permission for notifications. If both conditions are met, it registers a service worker and checks for an existing push subscription. Depending on whether a subscription exists, it updates the UI to indicate whether notifications are active or not.
  async connect() {
    // Browser must support service workers and push notifications to use this feature.
    if (!navigator.serviceWorker || !window.PushManager) {
      this.show("Browser ini tidak mendukung notifikasi push.", { enable: false, disable: false });
      return;
    }
    // User must have granted permission to receive notifications.
    if (Notification.permission === "denied") {
      this.show("Izin notifikasi diblokir. Ubah di pengaturan situs pada browser.", { enable: false, disable: false });
      return;
    }

    //  register the service worker and get the current push subscription (if any)
    this.registration = await navigator.serviceWorker.register("/service-worker.js")
    const subscription = await this.registration.pushManager.getSubscription()
    
    // subscription is null if the user has not yet subscribed, or if they have unsubscribed
    if (subscription) {
      this.show("Notifikasi aktif di perangkat ini.", { enable: false, disable: true })
    } else {
      this.show("Notifikasi belum aktif di perangkat ini.", { enable: true, disable: false })
    }
  }

   // Asks permission, subscribes this browser at the push service, then saves it in Rails.
  async enable() {
    const permission = await Notification.requestPermission()
    if (permission !== "granted") {
      this.show("Izin notifikasi diblokir. Ubah di pengaturan situs pada browser.", { enable: false, disable: false })
      return
    }

    try {
      const subscription = await this.registration.pushManager.subscribe({
        userVisibleOnly: true, // required by Chrome: every push MUST show a notification
        applicationServerKey: urlBase64ToUint8Array(this.publicKeyValue)
      })

      const response = await fetch("/push_subscription", {
        method: "POST",
        headers: this.headers(),
        body: JSON.stringify({ push_subscription: subscription.toJSON() })
      })

      if (response.ok) {
        this.show("Notifikasi aktif di perangkat ini.", { enable: false, disable: true })
      } else {
        // the server refused (e.g. 422): undo in the browser too, so both sides agree
        await subscription.unsubscribe()
        this.show("Gagal mengaktifkan notifikasi.", { enable: true, disable: false })
      }
    } catch (error) {
      // subscribe() or fetch() threw: bad key, push service unreachable, network down...
      console.error(error)
      this.show("Gagal mengaktifkan notifikasi.", { enable: true, disable: false })
    }
  }

  // The disable() method is called when the user clicks the "Disable" button to unsubscribe from push notifications. It retrieves the current push subscription and, if it exists, sends a request to the server to delete the subscription. After that, it unsubscribes the user from push notifications and updates the UI to indicate that notifications are no longer active. If there is no existing subscription, it simply shows a message indicating that notifications are not active.
  async disable() {
    const subscription = await this.registration.pushManager.getSubscription()
    if (!subscription) return this.show("Notifikasi belum aktif di perangkat ini.", { enable: true, disable: false })

    // Send a request to the server to delete the push subscription. If the server responds with a success status, unsubscribe the user and show a message indicating that notifications are no longer active. If there is an error, show an error message.
    const response = await fetch("/push_subscription", { method: "DELETE", headers: this.headers(),
      body: JSON.stringify({ endpoint: subscription.endpoint }) })
    if (response.ok) {
      await subscription.unsubscribe()
      this.show("Notifikasi belum aktif di perangkat ini.", { enable: true, disable: false })
    } else {
      this.show("Gagal mematikan notifikasi. Coba lagi.", { enable: false, disable: true })
    }
  }

  // --- helpers ---

  show(message, { enable, disable }) {
    this.statusTarget.textContent = message
    this.enableButtonTarget.hidden = !enable
    this.disableButtonTarget.hidden = !disable
  }

  headers() {
    return {
      "Content-Type": "application/json",
      "X-CSRF-Token": document.querySelector("meta[name='csrf-token']").content
    }
  }
}

// The VAPID public key is base64url text; the Push API wants raw bytes.
function urlBase64ToUint8Array(base64String) {
  const padding = "=".repeat((4 - (base64String.length % 4)) % 4)
  const base64 = (base64String + padding).replace(/-/g, "+").replace(/_/g, "/")
  return Uint8Array.from(atob(base64), (char) => char.charCodeAt(0))
}