# Web Push untuk Pelanggan: Service Worker, Subscription, Preferensi, Fallback — Desain

Tanggal: 2026-12-09. Status: menunggu persetujuan pemilik.

## Tujuan dan alasan
Pemilik proyek ingin **belajar** menerapkan Web Push: service worker, subscription, preferensi, dan jalur cadangan (fallback). Wadahnya fitur nyata: pelanggan menerima notifikasi push di browser/HP-nya untuk kejadian pesanan yang penting, **termasuk saat tab situs sudah ditutup**. Lonceng di aplikasi hanya terlihat kalau situs sedang dibuka, dan email sering terlambat dibaca.

Fitur ini menambah satu jalur kirim baru di atas fondasi yang sudah ada (`Notifier`, `Notification`, `NotificationJob`, `OrderMailer`, Sidekiq). Tidak ada yang diganti.

## Keputusan pemilik
- **Cakupan: pelanggan saja.** Admin tidak ikut di pekerjaan ini.
- **Pendekatan A**: gem `web-push` + service worker bawaan Rails (`app/views/pwa/service-worker.js`) + Stimulus controller + satu job Sidekiq.
- "Fallback" berarti: kalau push tidak bisa sampai, pelanggan tetap menerima lonceng di aplikasi, dan email untuk jenis yang memang sudah mengirim email.

## Pendekatan
**Cara membangun Web Push**
- **A. Gem `web-push` + service worker bawaan Rails + Stimulus — dipilih.** Semua bagian terlihat dan sesuai stack (importmap, Stimulus, Sidekiq). Konsekuensi: VAPID key dan siklus hidup subscription diurus sendiri, dan itu memang bahan belajarnya.
- B. Gem `webpush` dengan model/controller jadi — ditolak: banyak yang tersembunyi, sulit disambungkan ke `Notification`/`Notifier` milik sendiri, dan mengurangi pemahaman.
- C. Layanan pihak ketiga (OneSignal/Firebase) — ditolak: data keluar dari aplikasi, bergantung pada vendor, dan tidak mengajarkan VAPID/subscription.

**Titik pemicu pengiriman** (pilihan Claude; bisa diganti saat persetujuan)
- 1. Jalur ketiga sejajar di `Notifier.call` (seperti `NotificationJob` dan mailer) — ditolak: `Notifier` tidak tahu apakah notifikasi benar-benar baru dibuat, sehingga retry bisa mengirim push ganda.
- 2. **`after_create_commit` pada `Notification` meng-enqueue `WebPushJob` — dipilih.** `NotificationJob` memakai `create_or_find_by!`; callback ini hanya terpicu saat baris benar-benar baru dibuat, jadi retry tidak menghasilkan push ganda. Sesuai pola `broadcast_bell` yang sudah ada, dan teks push bisa memakai `NotificationsHelper#notification_text` yang sama dengan lonceng.

## Cakupan
**Kejadian yang bisa di-push (pelanggan):** `payment_confirmed`, `payment_rejected`, `order_shipped`, `unpaid_reminder`, `refund_account_needed`. Daftar ini dibuat sebagai konstanta (mis. `PUSHABLE_KINDS`); jenis lain (termasuk semua jenis admin) tidak pernah dikirim sebagai push. `order_created` sengaja tidak masuk karena pelanggan baru saja melakukannya sendiri.

**Komponen:**
1. **Kunci VAPID.** Sepasang kunci dibuat sekali (`WebPush.generate_key`), disimpan lewat environment (`VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`, `VAPID_SUBJECT` berupa `mailto:` kontak toko), dimuat dari `.env` lewat dotenv yang sudah ada. Kunci privat tidak pernah masuk git.
2. **Service worker.** Aktifkan route PWA di [routes.rb](../../../config/routes.rb) (baris 129–131) agar `/service-worker.js` tersedia di root scope. Isi `app/views/pwa/service-worker.js` dengan handler `push` (menampilkan notifikasi dari payload JSON `{title, options}`) dan `notificationclick` (fokus ke tab yang sudah terbuka atau buka halaman pesanan).
3. **Tabel `push_subscriptions`.** `user_id`, `endpoint` (unik), `p256dh`, `auth`, `user_agent`. Satu user boleh punya banyak (HP + laptop).
4. **Tabel `notification_preferences`.** `user_id`, `kind`, `push_enabled`; unik per (`user_id`, `kind`). Tidak ada baris berarti **default aktif**. Hanya lima jenis di atas yang punya preferensi.
5. **`PushSubscriptionsController`** (`create`, `destroy`), hanya untuk `current_user`. `create` bersifat upsert berdasarkan `endpoint`: kalau endpoint sudah ada (mis. akun lain pernah login di browser yang sama), subscription dipindahkan ke user yang sedang login.
6. **Stimulus controller** untuk tombol "Aktifkan / Matikan notifikasi di perangkat ini": mendaftarkan service worker, meminta izin, memanggil `pushManager.subscribe` dengan kunci publik VAPID, lalu mengirim hasilnya ke Rails dengan token CSRF. Menangani tiga keadaan: browser tidak mendukung, izin ditolak, dan sudah berlangganan.
7. **Halaman pengaturan notifikasi** di area profil: tombol perangkat di atas + daftar toggle per jenis kejadian (teks bahasa Indonesia).
8. **`WebPushJob`** (Sidekiq): menerima `Notification`, berhenti diam-diam kalau jenisnya tidak ada di `PUSHABLE_KINDS` atau preferensi user mematikannya, lalu meng-enqueue satu **`WebPushDeliveryJob` per perangkat** yang mengirim payload terenkripsi lewat gem `web-push`. Dipecah per perangkat agar retry satu perangkat tidak mengirim ulang ke perangkat lain (keputusan Claude saat menyusun plan).
9. **Pembersihan dan fallback.**
   - Push service menjawab 404/410 (subscription mati): subscription itu dihapus.
   - Error sementara (timeout, 5xx, 429): job di-retry dengan backoff.
   - User tanpa subscription, izin ditolak, browser tidak mendukung, atau semua pengiriman gagal: tidak ada push; lonceng dan email berjalan seperti sekarang, tidak diubah.
   - Kegagalan push tidak boleh membuat `Notification` atau transisi pesanan gagal (job berjalan terpisah dan setelah commit).

**Isi push:** judul singkat ("E Commerce", nama aplikasi di layout) dan teks dari `notification_text` (memuat nomor invoice), serta path tujuan `order_path(order)` untuk klik. Tidak ada data pribadi lain.

## Bukan tujuan
- Push untuk admin, chat, atau jenis kejadian di luar lima di atas.
- Tombol "tandai dibaca" otomatis saat notifikasi push diklik (klik hanya membuka halaman pesanan).
- Mode offline/cache, manifest "installable", ikon aplikasi, atau fitur PWA lain selain push.
- Dukungan iOS Safari yang mensyaratkan situs di-"Add to Home Screen" (dicatat sebagai keterbatasan, tidak diuji).
- Push ke banyak penyedia sekaligus, SMS, WhatsApp.
- Halaman admin untuk melihat subscription.

## Anti-tujuan (dianggap gagal walau secara teknis jalan)
- Push ganda untuk satu notifikasi karena job di-retry atau dijalankan dua kali.
- Pelanggan A menerima push milik pelanggan B (terutama di browser yang dipakai bergantian: subscription harus pindah ke user yang login).
- Pelanggan A bisa membuat, menghapus, atau melihat subscription/preferensi milik B.
- Preferensi dimatikan tetapi push tetap terkirim.
- Gagal kirim push (atau push service down) membuat notifikasi, email, atau transisi pesanan ikut gagal.
- Subscription mati menumpuk dan dicoba terus selamanya.
- Kunci privat VAPID masuk ke git, log, atau dikirim ke browser.
- Isi push membocorkan data di luar nomor invoice dan teks yang sudah tampil di lonceng.
- Pemilik menerima kode jadi tanpa paham alasannya (tujuan belajar gagal).

## Batasan
- Rails 8.1, importmap, Stimulus, Sidekiq (Redis), PostgreSQL, Minitest. Tidak menambah bundler JS.
- Web Push hanya jalan di HTTPS; `localhost` dikecualikan untuk development.
- Content Security Policy saat ini tidak diaktifkan di `config/initializers/content_security_policy.rb`; kalau diaktifkan nanti, `/service-worker.js` harus tetap diizinkan.
- **Production di luar cakupan (keputusan Claude, mengikuti fitur notifikasi sebelumnya yang juga tidak men-deploy sungguhan).** Kunci VAPID dibaca dari ENV saja. `dotenv-rails` hanya aktif di development/test, `config/deploy.yml` masih template, dan `force_ssl` belum diaktifkan, jadi di production push belum akan jalan. Celah ini dicatat; menyiapkan secret Kamal dan HTTPS adalah pekerjaan terpisah saat deploy sungguhan.
- Semua teks tampilan dalam bahasa Indonesia, mengikuti `NotificationsHelper`.
- Test tidak boleh memanggil push service sungguhan: pengiriman gem di-stub.

## Cara mengerjakan (usulan Claude, sama seperti fitur notifikasi sebelumnya)
Pemilik menulis kodenya sendiri; Claude membimbing langkah demi langkah (menjelaskan konsep, memberi tugas kecil, memeriksa hasilnya) dan tidak menulis fitur ini sendirian. Urutan belajar yang diusulkan: (1) kunci VAPID + service worker + tombol berlangganan, lalu cek subscription tersimpan; (2) `WebPushJob` + hook di `Notification`, uji dengan push nyata ke browser di localhost; (3) preferensi; (4) fallback/pembersihan dan tes.

## Diserahkan kepada pembangun
- Nama kolom/kelas persisnya, bentuk halaman pengaturan, dan teks tombol.
- Pilihan retry (jumlah percobaan dan backoff) selama error sementara di-retry dan 404/410 menghapus subscription.
- Apakah subscription ikut dihapus saat logout (default usulan: tidak; perangkat tetap berlangganan sampai dimatikan atau berpindah user).
- Struktur test (job, controller, model) mengikuti pola test yang ada di `test/jobs` dan `test/services/notifier_test.rb`.
