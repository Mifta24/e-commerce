// Stimulus controller untuk percakapan chat: gulir ke bawah tiap ada pesan baru, dan reset form tiap berhasil mengirim pesan
import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["daftar", "form"]

    //   untuk mengawasi daftar pesan: tiap ada gelembung baru, gulir ke bawah
  connect() {
    this.keBawah()
    // awasi daftar: tiap ada gelembung baru, gulir ke bawah
    this.pengamat = new MutationObserver(() => this.keBawah())
    this.pengamat.observe(this.daftarTarget, { childList: true })
  }

    //   hentikan pengawasan daftar pesan saat controller dilepas
  disconnect() {
    this.pengamat.disconnect()
  }
    //   reset form setelah berhasil mengirim pesan
  reset(event) {
    if (!event.detail.success) return // gagal: biarkan ketikan tetap ada

    this.formTarget.reset()
    this.formTarget.querySelector("textarea").focus()
  }
    //   gulir
  keBawah() {
    this.daftarTarget.scrollTop = this.daftarTarget.scrollHeight
  }
}