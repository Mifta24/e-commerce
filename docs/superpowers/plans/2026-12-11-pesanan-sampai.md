# Pesanan Sampai dan Pesanan Selesai yang Final — Rencana Belajar & Implementasi

> **Untuk pelaksana:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans. Rencana ini ditulis sebagai panduan belajar. **Claude menulis tes merah, pemilik mengetik kode produknya, Claude memeriksa, lalu pemilik commit.** Langkah memakai checkbox (`- [ ]`).

**Tujuan:** Admin menandai pesanan `shipped` menjadi `delivered` ("Sudah Sampai"). Pembeli hanya bisa retur dari `delivered`. `completed` menjadi final: ditekan pembeli ("Pesanan Selesai") atau otomatis (3 hari setelah sampai, atau 5 hari setelah dikirim bila tidak pernah ditandai sampai). Retur yang masih berjalan menahan penyelesaian.

**Arsitektur:** Status enum baru `delivered` (nomor 3, di antara `shipped` dan `completed`) dan kolom `orders.delivered_at`. Satu konsep "retur yang sedang berjalan" (`ReturnRequest.in_progress`, `Order#return_in_progress?`) dipakai oleh semua aturan penyelesaian, job, tampilan, dan form rating. Semua transisi tetap memakai pola `with_lock` dan mengembalikan `true`/`false`, seperti `ship`/`receive`/`cancel` yang sudah ada.

**Tech Stack:** Rails 8.1, PostgreSQL, minitest (tanpa fixture), Solid Queue (job berulang), Bootstrap.

**Spec:** [docs/superpowers/specs/2026-12-11-pesanan-sampai-design.md](../specs/2026-12-11-pesanan-sampai-design.md)

## Global Constraints

- `enum :status`: `pending 0, paid 1, shipped 2, delivered 3, completed 4, canceled 5, returned 6` (keputusan pemilik 2026-12-14; aman hanya karena data dummy dan database dibangun ulang). Kolom `orders.delivered_at` (datetime, boleh kosong).
- Konfigurasi `Rails.configuration.x.returns`: `delivered_complete_days` dari `ENV["DELIVERED_COMPLETE_DAYS"]`, default `3`; `auto_complete_days` default `5` (ENV `AUTO_COMPLETE_DAYS` tetap); `window_days`/`RETURN_WINDOW_DAYS` dihapus.
- Retur sedang berjalan = status `requested`, `approved`, `shipped_back`. Selama itu pesanan **tidak bisa** diselesaikan oleh pembeli, admin, maupun job; pemeriksaannya di dalam `with_lock`.
- Retur hanya dari `delivered` (`delivered?` dan `delivered_at` terisi). `completed` tidak bisa diretur. Pengecualian: permintaan lama yang sudah berjalan untuk pesanan `completed` tetap bisa `accept`.
- `SOLD_STATUSES = %w[paid shipped delivered completed]`.
- Rating: `User#purchased?` tidak berubah (hanya `completed`). Form rating disembunyikan hanya saat `return_in_progress?`.
- Teks persis: label `"Sudah Sampai"`; pesan blocker `"Pengembalian hanya bisa diajukan setelah pesanan sampai."`; tombol pembeli `"Pesanan Selesai"` dengan konfirmasi `"Setelah pesanan selesai, pengembalian tidak bisa diajukan lagi. Lanjutkan?"`; tombol admin `"Tandai Sudah Sampai"`; notifikasi `"Pesanan <invoice> sudah sampai. Selesaikan pesanan atau ajukan pengembalian sebelum <dd-mm-YYYY>."`; label preferensi `"Pesanan sampai"`.
- Notifikasi `order_delivered`: in-app + web push, **tanpa email** (tidak masuk `Notifier::EMAIL_KINDS`).
- Teks untuk pengguna berbahasa Indonesia. Tes ditulis Claude, berbahasa Inggris seperti tes yang ada.

## Review Focus

Kasus yang tersirat dari spec dan paling mungkin mengganggu pengguna; tiap baris punya tesnya di task yang disebut.

1. Job sudah memuat pesanan, lalu pembeli mengajukan retur sebelum `complete` berjalan: `complete` harus `false` dan pesanan tetap `delivered` (Task 3).
2. Retur ditolak setelah batas 3 hari lewat: job berikutnya langsung menyelesaikan pesanan (batas tidak diulang) (Task 3).
3. Request manual `PATCH /orders/:id/receive` untuk pesanan dengan retur berjalan, atau yang sudah `completed`: ditolak, status tidak berubah (Task 6).
4. Admin menekan "Tandai Sudah Sampai" dua kali, atau pada pesanan `paid`/`completed`: `false`, `delivered_at` tidak berubah, tidak ada notifikasi kedua (Task 2).
5. `accept` pada pesanan `paid`/`shipped` (permintaan yang dipaksa ada): gagal, tanpa refund, stok tidak berubah. Permintaan lama untuk pesanan `completed` tetap bisa `accept` (Task 4).

## Struktur File

| File | Tugas |
|------|-------|
| `db/migrate/<ts>_add_delivered_at_to_orders.rb` (baru), `app/models/order.rb`, `app/models/return_request.rb`, `config/initializers/returns.rb`, `app/helpers/orders_helper.rb` | status, kolom, konfigurasi, retur berjalan, label |
| `app/models/order.rb`, `app/models/notification.rb`, `app/models/notification_preference.rb`, `app/helpers/notifications_helper.rb` | `deliver`, batas waktu, notifikasi |
| `app/models/order.rb`, `app/jobs/auto_complete_shipped_orders_job.rb` | penyelesaian dan job |
| `app/models/order.rb`, `app/models/return_request.rb` | aturan retur baru |
| `config/routes.rb`, `app/controllers/admin/orders_controller.rb`, `app/views/admin/orders/show.html.erb` | tombol admin |
| `app/controllers/orders_controller.rb`, `app/views/orders/show.html.erb` | halaman pembeli dan rating |
| `test/test_helpers/order_test_helper.rb` dan tes terkait (ditulis Claude) | tes |

Jalankan tes per file: `bin/rails test <file>`. Satu tes lama di `NotificationsControllerTest#test_index_is_paginated_20_per_page` sudah merah sebelum fitur ini; abaikan.

---

### Task 1: Status `delivered`, kolom, konfigurasi, dan "retur yang sedang berjalan"

**Konsep:** menambah nilai enum (di sini dengan menggeser nomor, karena datanya dummy), konfigurasi lewat ENV, dan satu konstanta yang dipakai banyak aturan.

**Files:**
- Create: `db/migrate/<ts>_add_delivered_at_to_orders.rb`
- Modify: `app/models/order.rb`, `app/models/return_request.rb`, `config/initializers/returns.rb`, `app/helpers/orders_helper.rb`, `test/test_helpers/order_test_helper.rb`
- Test: `test/models/order_test.rb`, `test/models/return_request_test.rb`, `test/config/returns_config_test.rb`, `test/models/user_test.rb`, `test/helpers/orders_helper_test.rb`

**Interfaces:**
- Produces: `Order.statuses["delivered"] == 3`; `orders.delivered_at`; `Rails.configuration.x.returns.delivered_complete_days -> Integer`; `ReturnRequest::IN_PROGRESS_STATUSES = %w[requested approved shipped_back]`; scope `ReturnRequest.in_progress`; `Order#return_in_progress? -> Boolean`; `OrdersHelper::ORDER_STATUS["delivered"][:label] == "Sudah Sampai"`; helper tes `create_delivered_order(user: @user, product: @product, delivered_at: 1.day.ago) -> Order` (status `delivered`, `shipped_at` sehari sebelum `delivered_at`, kurir/resi terisi, pembayaran `confirmed`, mirip `create_completed_order`).

- [ ] **Step 1 (Claude): Tulis tes merah.**
  - `returns_config_test`: `"delivered completion defaults to 3 days and the shipped fallback to 5"` → `delivered_complete_days == 3`, `auto_complete_days == 5`, `ship_back_days == 7`, semuanya Integer. Hapus pemeriksaan `window_days`.
  - `order_test`: `"delivered is status 6 and old values keep their numbers"` → `Order.statuses` sama dengan hash lama ditambah `"delivered" => 6`. `"sold includes delivered orders"`.
  - `return_request_test`: `"in_progress holds only requested, approved and shipped_back"` (buat satu permintaan per status lewat `create_return_request`, cocokkan isi scope). `"return_in_progress? follows the request status"` → `true` untuk ketiga status itu, `false` untuk `rejected`, `item_rejected`, `not_received`, `expired`, `canceled`, `accepted`, dan tanpa permintaan.
  - `user_test`: `"total_spent counts delivered orders"`. `"purchased? is false for a delivered order"`.
  - `orders_helper_test`: `"delivered has the label Sudah Sampai and a badge"` → `order_status_label("delivered") == "Sudah Sampai"`, `order_status_badge` tidak error.
- [ ] **Step 2: Jalankan** kelima file tes → merah.
- [ ] **Step 3 (pemilik): Migrasi** `bin/rails g migration AddDeliveredAtToOrders delivered_at:datetime`, lalu `bin/rails db:migrate`.
- [ ] **Step 4 (pemilik): Kode.** Enum dengan `delivered: 3` dan `SOLD_STATUSES` (Global Constraints). `config/initializers/returns.rb`: tambah `delivered_complete_days`, ubah default `auto_complete_days` menjadi `"5"`. `window_days` **jangan dihapus dulu**; Task 4 yang menghapusnya bersama pemakaiannya. `ReturnRequest::IN_PROGRESS_STATUSES` dan scope `in_progress`; `Order#return_in_progress?` memakai `return_requests.in_progress.exists?`. Label `"delivered"` di `ORDER_STATUS`, dengan warna yang berbeda dari "Dikirim" (pilihanmu).
- [ ] **Step 5: Jalankan** kelima file tes → hijau.
- [ ] **Step 6 (Claude): Periksa kode.** **Step 7 (pemilik): Commit.**

---

### Task 2: Admin menandai sampai, batas waktu, dan notifikasi `order_delivered`

**Konsep:** transisi status dengan `with_lock`, waktu yang dihitung dari konfigurasi, dan menambah jenis notifikasi baru di semua tempat yang mengenal daftar jenis.

**Files:**
- Modify: `app/models/order.rb`, `app/models/notification.rb`, `app/models/notification_preference.rb`, `app/helpers/notifications_helper.rb`
- Test: `test/models/order_test.rb`, `test/models/order_events_test.rb`, `test/models/notification_test.rb`, `test/models/notification_preference_test.rb`, `test/helpers/notifications_helper_test.rb`, `test/controllers/notification_settings_controller_test.rb`

**Interfaces:**
- Consumes: status `delivered`, `delivered_at`, `delivered_complete_days` (Task 1).
- Produces: `Order#deliver -> Boolean` (`shipped` → `delivered` + `delivered_at = Time.current`, di dalam `with_lock`; selain `shipped` → `false`; sukses memanggil `Notifier.call(:order_delivered, self)`); `Order#return_deadline -> Time | nil` (`delivered_at + delivered_complete_days.days`, `nil` bila `delivered_at` kosong); `Order#auto_complete_at -> Time | nil` (`delivered?` → `return_deadline`; `shipped?` → `shipped_at + auto_complete_days.days`; selain itu, atau waktunya kosong → `nil`); jenis notifikasi `"order_delivered"`.

- [ ] **Step 1 (Claude): Tulis tes merah.**
  - `order_test`: `"deliver moves a shipped order to delivered and records the time"`; `"deliver is false for every status except shipped"` (pending, paid, delivered, completed, canceled, returned: `delivered_at` tetap `nil` / tidak berubah); `"deliver twice: the second is false and delivered_at does not change"`; `"return_deadline is 3 days after delivered_at"`; `"auto_complete_at is 3 days after delivery, 5 days after shipping, nil otherwise"` (termasuk `completed` → `nil`).
  - `order_events_test`: `"delivering notifies the customer without an email"` → satu `NotificationJob` dengan `"order_delivered"`, tidak ada email antre; `"a failed deliver sends nothing"`.
  - `notification_test`: daftar `KINDS` yang diharapkan ditambah `order_delivered`; `"order_delivered goes to the order's customer"`.
  - `notification_preference_test` dan `notification_settings_controller_test`: daftar/label ditambah `"order_delivered" => "Pesanan sampai"`.
  - `notifications_helper_test`: `"order_delivered text names the invoice and the deadline"` → `delivered_at = Time.zone.local(2026, 12, 1, 10)`, teks persis `"Pesanan <invoice> sudah sampai. Selesaikan pesanan atau ajukan pengembalian sebelum 04-12-2026."`; teks tetap sama setelah pesanan menjadi `completed`.
- [ ] **Step 2: Jalankan** keenam file tes → merah.
- [ ] **Step 3 (pemilik): `Order#deliver`, `return_deadline`, `auto_complete_at`** menurut Interfaces. Notifikasi dikirim **di luar** blok `with_lock`, seperti `cancel_if_expired`.
- [ ] **Step 4 (pemilik): Notifikasi.** `order_delivered` di `Notification::KINDS`, di `recipients_for` (penerima `record.user`, sama dengan `order_shipped`), dan di `NotificationPreference::KINDS` + `LABELS`. `notification_text` memakai `return_deadline` (bukan `auto_complete_at`, supaya teks lama tetap benar setelah pesanan selesai), format `%d-%m-%Y`. `Notifier::EMAIL_KINDS` tidak diubah.
- [ ] **Step 5: Jalankan** perintah Step 2 → hijau.
- [ ] **Step 6 (Claude): Periksa kode.** **Step 7 (pemilik): Commit.**

---

### Task 3: Penyelesaian dari `shipped`/`delivered`, ditahan retur, dan job

**Konsep:** memeriksa ulang syarat di dalam kunci (kenapa scope job saja tidak cukup), dan scope dengan `or` + `where.not(id: subquery)`.

**Files:**
- Modify: `app/models/order.rb`, `app/jobs/auto_complete_shipped_orders_job.rb` (komentar), `config/recurring.yml` (komentar)
- Test: `test/models/order_test.rb`, `test/jobs/auto_complete_shipped_orders_job_test.rb`

**Interfaces:**
- Consumes: `return_in_progress?`, `ReturnRequest.in_progress` (Task 1); `deliver` (Task 2).
- Produces: `Order#receive -> Boolean` dan `Order#complete -> Boolean` (dari `shipped` atau `delivered`, dan tanpa retur berjalan, → `completed` + `completed_at`; diperiksa di dalam `with_lock`); `Order#completable? -> Boolean` (syarat yang sama, tanpa kunci, untuk tampilan); scope `Order.auto_completable` (`shipped` dengan `shipped_at < auto_complete_days.days.ago` **atau** `delivered` dengan `delivered_at < delivered_complete_days.days.ago`, dikurangi pesanan yang punya `ReturnRequest.in_progress`).

- [ ] **Step 1 (Claude): Tulis tes merah.**
  - `order_test`: `"receive and complete finish a delivered order"`; `"receive is false while a return is in progress"` (requested, approved, shipped_back: status tetap `delivered`, `completed_at` `nil`); `"complete is false when a return started after the job loaded the order"` (muat pesanan lewat `Order.auto_completable.first`, lalu buat permintaan `requested`, lalu `complete` → `false`); `"receive works again after the return is canceled or rejected"`. Tes `auto_completable` lama diganti: shipped 6 hari → masuk, 4 hari → tidak; delivered 4 hari → masuk, 2 hari → tidak; delivered lewat batas dengan retur berjalan → tidak; paid/completed → tidak.
  - `job_test`: angka lama 8/6 hari disesuaikan menjadi 6/4 (shipped); `"delivered orders past 3 days are completed"`; `"orders with a return in progress are skipped"`; `"an order whose return was rejected after the deadline is completed on the next run"`.
- [ ] **Step 2: Jalankan** kedua file tes → merah.
- [ ] **Step 3 (pemilik): Ubah `finish_shipped`** (nama boleh diganti, misalnya `finish`) supaya menerima `shipped` dan `delivered` dan menolak bila `return_in_progress?`, semuanya di dalam `with_lock`. Tambah `completable?`.
- [ ] **Step 4 (pemilik): Ganti scope `auto_completable`** menurut Interfaces. Perbarui komentar di job dan `config/recurring.yml` (tidak lagi "7 hari setelah dikirim").
- [ ] **Step 5: Jalankan** perintah Step 2, lalu `test/controllers/orders_controller_test.rb` dan `test/controllers/admin/orders_controller_test.rb` → hijau.
- [ ] **Step 6 (Claude): Periksa kode.** **Step 7 (pemilik): Commit.**

---

### Task 4: Retur hanya dari `delivered`; `accept` memeriksa status pesanan

**Konsep:** menghapus aturan lama (jendela 7 hari) dengan bersih, dan pengecualian untuk data lama.

**Files:**
- Modify: `app/models/order.rb`, `app/models/return_request.rb`, `config/initializers/returns.rb`
- Test: `test/models/order_test.rb`, `test/models/return_request_test.rb`, `test/controllers/return_requests_controller_test.rb`, `test/controllers/admin/return_requests_controller_test.rb`, `test/test_helpers/order_test_helper.rb`

**Interfaces:**
- Consumes: `create_delivered_order` (Task 1).
- Produces: `Order#return_blocker -> String | nil`. Syarat pertama: `delivered?` dan `delivered_at` terisi, selain itu `"Pengembalian hanya bisa diajukan setelah pesanan sampai."`. Syarat lain tetap, dengan urutan yang sama. `ReturnRequest#accept` hanya berhasil bila pesanan `delivered` atau `completed`. `completed` di sini selalu permintaan lama, karena permintaan baru untuk `completed` sudah ditolak `return_blocker`. Selain itu `errors[:base]` berisi `"Status pesanan tidak memungkinkan pengembalian."` dan hasilnya `false` tanpa refund dan tanpa mengubah stok.

- [ ] **Step 1 (Claude): Sesuaikan dan tulis tes merah.**
  - `return_request_test` dan kedua controller test retur: data dasar diganti dari `create_completed_order` ke `create_delivered_order`; tes jendela 7 hari (`completed_at: 8.days.ago`, `30.days.ago`) dihapus.
  - `order_test`: tes `return_blocker` lama diganti. `"return_blocker is nil for a delivered, paid order"`; `"return_blocker rejects every status except delivered"` (pending, paid, shipped, completed, canceled, returned → pesan persis); `"return_blocker rejects a delivered order without delivered_at"`; tes refund/pembayaran/permintaan aktif dipindah ke `delivered`. Hapus kedua tes batas 7 hari.
  - `return_request_test`: `"accept moves a delivered order to returned"`; `"accept still works for a request on a legacy completed order"`; `"accept is refused when the order is neither delivered nor completed"` (pesanan dipaksa `shipped` lewat `update_columns` setelah permintaan `shipped_back`: hasil `false`, tidak ada `Refund`, stok tetap, permintaan tetap `shipped_back`); `"a request that ends without a refund leaves the order delivered"` (reject, reject_item, mark_not_received, expire, cancel).
  - `return_requests_controller_test`: `"a completed order cannot be returned through a manual request"` dan `"a shipped order cannot be returned through a manual request"` → tidak ada `ReturnRequest` baru.
- [ ] **Step 2: Jalankan** kelima file tes → merah.
- [ ] **Step 3 (pemilik): `return_blocker`** menurut Interfaces; hapus syarat jendela waktu. Hapus `window_days` dari `config/initializers/returns.rb`, lalu pastikan `grep -rn "window_days\|RETURN_WINDOW_DAYS" app config test` kosong.
- [ ] **Step 4 (pemilik): `accept`** memeriksa status pesanan **di dalam** `order.with_lock`, sebelum stok dan refund, lalu `next false` dengan pesan di Interfaces.
- [ ] **Step 5: Jalankan** perintah Step 2 → hijau.
- [ ] **Step 6 (Claude): Periksa kode.** **Step 7 (pemilik): Commit.**

---

### Task 5: Halaman pesanan admin

**Konsep:** rute `member` baru dan tombol yang muncul menurut status.

**Files:**
- Modify: `config/routes.rb`, `app/controllers/admin/orders_controller.rb`, `app/views/admin/orders/show.html.erb`
- Test: `test/controllers/admin/orders_controller_test.rb`

**Interfaces:**
- Consumes: `deliver`, `auto_complete_at` (Task 2); `completable?`, `complete` (Task 3).
- Produces: `PATCH /admin/orders/:id/deliver` (`deliver_admin_order_path`). Sukses: redirect ke halaman pesanan dengan notice `"Pesanan ditandai sudah sampai."`. Gagal: alert `"Hanya pesanan yang sedang dikirim yang bisa ditandai sampai."`. Alert `complete` yang gagal menjadi `"Pesanan ini tidak bisa diselesaikan sekarang."`.

- [ ] **Step 1 (Claude): Tulis tes merah.** `"admin marks a shipped order as delivered"`; `"deliver on a paid order shows the alert and changes nothing"`; `"a customer cannot mark an order delivered"` (status tetap, diarahkan seperti rute admin lain); `"show has the deliver button only for shipped orders"` (`button` dengan teks `"Tandai Sudah Sampai"`); `"show hides the complete button while a return is in progress"`; `"show displays the delivery time and the auto-complete date"` (format `%d-%m-%Y`); `"orders index filter accepts delivered"` (`?status=delivered` hanya menampilkan pesanan `delivered`).
- [ ] **Step 2: Jalankan** `bin/rails test test/controllers/admin/orders_controller_test.rb` → merah.
- [ ] **Step 3 (pemilik): Rute, action `deliver`** (tambahkan ke `before_action :set_order`), dan tampilan. Tombol "Tandai selesai" sekarang muncul bila `@order.completable?`, bukan hanya `shipped?`. Letak dan teks keterangan waktu bebas, asalkan memuat tanggal `delivered_at` dan `auto_complete_at`.
- [ ] **Step 4: Jalankan** perintah Step 2 → hijau.
- [ ] **Step 5 (Claude): Periksa kode.** **Step 6 (pemilik): Commit.**

---

### Task 6: Halaman pesanan pembeli dan form rating

**Konsep:** tampilan yang mengikuti aturan model (`completable?`, `return_blocker`, `return_in_progress?`) dan tidak membuat aturan sendiri.

**Files:**
- Modify: `app/controllers/orders_controller.rb`, `app/views/orders/show.html.erb`
- Test: `test/controllers/orders_controller_test.rb`

**Interfaces:**
- Consumes: `completable?`, `receive` (Task 3); `auto_complete_at` (Task 2); `return_blocker` (Task 4); `return_in_progress?` (Task 1).
- Produces: notice `receive` yang berhasil menjadi `"Pesanan selesai. Terima kasih!"`. Alert yang gagal tetap `"Pesanan ini tidak bisa diselesaikan."`.

- [ ] **Step 1 (Claude): Sesuaikan dan tulis tes merah.** Tes "Pesanan Diterima" lama diganti. `"Pesanan Selesai button appears for shipped and delivered orders with the confirm text"` (`data-turbo-confirm` persis); `"Pesanan Selesai is hidden while a return is in progress"`; `"Ajukan Pengembalian appears only for delivered orders"` (tidak untuk shipped dan completed); `"page shows the auto-complete date"` dan `"page says auto-completion is paused while a return is in progress"`; `"receive is refused for a completed order and for an order with a return in progress"` (status tidak berubah, alert); `"delivered status shows the Sudah Sampai badge"`; rating: `"rating form is hidden for a delivered order"`, `"rating form is shown for a completed order whose return was rejected"` (juga `item_rejected`), `"rating form is hidden while a legacy completed order has a return in progress"`. Tes lama yang memakai `completed_at: 8.days.ago` untuk tombol retur dihapus.
- [ ] **Step 2: Jalankan** `bin/rails test test/controllers/orders_controller_test.rb` → merah.
- [ ] **Step 3 (pemilik): Tampilan.** Tombol memakai `@order.completable?`. Keterangan "Selesai otomatis pada <dd-mm-YYYY>" bila ada `auto_complete_at` dan tidak ada retur berjalan. Bila retur berjalan, tampilkan teks yang memuat persis "Penyelesaian otomatis ditunda" (sisa kalimat bebas, mis. "Penyelesaian otomatis ditunda selama permintaan pengembalian berjalan."). Baris "Diterima:" untuk `completed_at` menjadi "Selesai:". Tampilkan juga "Sampai <tanggal>" bila `delivered_at` ada. Syarat form rating diubah menjadi `@can_rate && !@order.return_in_progress?`, dan komentarnya diperbarui.
- [ ] **Step 4 (pemilik): Notice** `receive` menurut Interfaces.
- [ ] **Step 5: Jalankan** perintah Step 2 → hijau.
- [ ] **Step 6 (Claude): Periksa kode.** **Step 7 (pemilik): Commit.**

---

### Task 7: Penutup

- [ ] **Step 1 (pemilik):** Perbarui komentar lama yang menyebut `paid shipped completed` (`app/models/product.rb` sekitar baris 35–37) dan komentar `return_blocker`/`receive` yang masih berbicara tentang "diterima" atau "7 hari".
- [ ] **Step 2: Jalankan** `bin/rails test` → hijau, kecuali tes notifikasi lama yang memang sudah merah.
- [ ] **Step 3: Cek di browser** (`bin/dev`). Sebagai admin, kirim pesanan lalu tandai sampai, dan pastikan pembeli mendapat notifikasi. Sebagai pembeli, ajukan retur dan pastikan tombol "Pesanan Selesai" hilang. Setelah admin menolak retur, tekan "Pesanan Selesai" lalu beri rating.
- [ ] **Step 4 (Claude):** Status spec diubah menjadi "selesai"; catatan di spec rating ([2026-11-26-product-ratings-design.md](../specs/2026-11-26-product-ratings-design.md)) bahwa retur kini hanya dari `delivered`, dan rating setelah retur ditolak diizinkan.
- [ ] **Step 5 (pemilik): Commit.**
