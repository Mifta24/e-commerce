# Retur Tahap 1: Pesanan Diterima Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Pelanggan bisa menyelesaikan pesanan `shipped` sendiri lewat tombol "Pesanan Diterima", dan pesanan yang tidak ditekan selesai otomatis, dengan waktu selesai tercatat.

**Architecture:** Kolom baru `orders.completed_at` diisi oleh semua jalur penyelesaian (`Order#receive` untuk pelanggan, `Order#complete` untuk admin dan job). Semua jalur memakai `with_lock` dan hanya dari status `shipped`, jadi aksi ganda tidak berefek. Penyelesaian otomatis berupa job terjadwal, mengikuti pola `ExpireUnpaidOrdersJob`.

**Tech Stack:** Rails 8.1, PostgreSQL, Solid Queue, Minitest.

**Spec:** `docs/superpowers/specs/2026-12-01-retur-refund-design.md` (bagian 5.1, 5.8, tahap 1 di bagian 8). Tahap 2 sampai 6 (retur, pemeriksaan, kedaluwarsa) bukan bagian rencana ini.

## Global Constraints

- Teks UI dan komentar berbahasa Indonesia; kelas dan method berbahasa Inggris seperti di spec.
- Enum `Order.status` (`pending, paid, shipped, completed, canceled`) tidak berubah. Ulasan produk tetap memakai `orders.completed` (`User#sudah_membeli?`).
- Konfigurasi lewat `Rails.configuration.x.returns` dari ENV, mengikuti `config/initializers/payment.rb`: `RETURN_WINDOW_DAYS` (7), `RETURN_SHIP_BACK_DAYS` (7), `AUTO_COMPLETE_DAYS` (7).
- `config/recurring.yml` hanya berlaku di production; di development job dijalankan manual.
- Baseline suite saat rencana ini ditulis: `bin/rails test` = 11 failures dan 36 errors (36 tes lama di Addresses, Carts, Categories, Home, Passwords, Products, Sessions, ditambah 11 tes tahap lama yang ditunda: `FakeGateway::ChargesController` 7, `FakeGateway::Charge` 2, riwayat callback admin 2). Jangan diperbaiki dan jangan ditambah.
- Pembagian kerja: tes ditulis dan divalidasi dengan implementasi acuan di salinan terpisah (git worktree dengan database sendiri), kode aplikasi ditulis pemilik proyek, dan pemilik yang commit.
- Setelah `db:migrate`, `db/schema.rb` ikut membawa tabel `conversations` dan `messages` dari database development; bersihkan sebelum commit.

## Review Focus

1. Pelanggan menekan "Pesanan Diterima" dua kali: kedua kali tanpa error, `completed_at` tidak berubah (Task 1 dan 2).
2. Pelanggan menekan tombol untuk pesanan milik orang lain: 404 dan pesanan tidak berubah (Task 2).
3. Admin menekan "Tandai selesai" sesudah pelanggan menerima: ditolak dengan pesan, `completed_at` tidak berubah (Task 1).
4. Satu pesanan tidak valid saat penyelesaian otomatis tidak menghentikan pesanan lain (Task 3).
5. Pesanan `completed` lama (sebelum migrasi) tidak boleh punya `completed_at` kosong, karena batas retur di tahap berikutnya bergantung padanya (Task 1, langkah verifikasi data).

---

### Task 1: `completed_at`, `Order#receive`, dan konfigurasi

**Files:**
- Create: `db/migrate/<ts>_add_completed_at_to_orders.rb`, `config/initializers/returns.rb`
- Modify: `app/models/order.rb` (method `complete` sekitar baris 153, method baru `receive`)
- Test: `test/models/order_test.rb`, `test/config/returns_config_test.rb`

**Interfaces:**
- Produces:
  - Kolom `orders.completed_at` (datetime, boleh kosong).
  - `Order#receive -> Boolean`: `shipped` menjadi `completed` di dalam `with_lock`, mengisi `completed_at`; `false` bila status bukan `shipped` (termasuk sudah `completed`).
  - `Order#complete -> Boolean` (sudah ada): perilaku sama dengan `receive`; `completed_at` terisi. Boleh dibuat sebagai satu implementasi bersama.
  - `Rails.configuration.x.returns.window_days`, `.ship_back_days`, `.auto_complete_days` (integer; default 7, 7, 7).

- [ ] **Step 1: Tulis tes gagal.** Di `order_test.rb` (setup sudah ada user, produk, pesanan `:pending`; tambahkan helper yang membuat pesanan `:shipped` dengan `shipped_at: 1.day.ago`):
  - `"receive menyelesaikan pesanan shipped dan mencatat waktu selesai"`: `assert @order.receive`, `completed?`, `completed_at` dalam 5 detik dari `Time.current`.
  - `"receive tidak berlaku untuk status selain shipped"`: untuk `pending`, `paid`, `canceled`: `assert_not receive` dan status serta `completed_at` tidak berubah.
  - `"receive dua kali: yang kedua false dan completed_at tidak berubah"`: simpan `completed_at` pertama, panggil lagi, bandingkan.
  - `"complete oleh admin mengisi completed_at"`.
  - `"complete setelah receive ditolak dan tidak mengubah completed_at"`.
  - `"pelanggan yang sudah menerima barang boleh menilai produk"`: `@user.sudah_membeli?(@produk)` bernilai true setelah `receive`.
  Di `test/config/returns_config_test.rb` (`ActiveSupport::TestCase`): ketiga konfigurasi bernilai 7 dan bertipe Integer.

- [ ] **Step 2: Jalankan** `bin/rails test test/models/order_test.rb test/config/returns_config_test.rb` → FAIL (`receive` dan kolom belum ada).

- [ ] **Step 3: Migrasi** `AddCompletedAtToOrders` dengan `up`/`down`: tambah kolom `completed_at` (datetime), lalu isi baris lama: `UPDATE orders SET completed_at = updated_at WHERE status = 3`. `down` menghapus kolom. Jalankan `bin/rails db:migrate`, bersihkan `schema.rb`.

- [ ] **Step 4: Konfigurasi** `config/initializers/returns.rb`: tiga nilai integer dari `ENV.fetch("RETURN_WINDOW_DAYS", "7").to_i` dan dua lainnya, di `Rails.application.config.x.returns`.

- [ ] **Step 5: Implementasi** `Order#receive` dan perbarui `Order#complete` supaya keduanya memakai satu method privat yang menjalankan `with_lock { return false unless shipped?; update!(status: :completed, completed_at: Time.current); true }`. Satu implementasi bersama, dua nama publik (`receive` untuk pelanggan, `complete` untuk admin dan job), supaya aturan tidak bisa menyimpang.

- [ ] **Step 6: Jalankan** tes Step 2 → PASS; `bin/rails test` → angka sama dengan baseline.

- [ ] **Step 7: Verifikasi data lama:** `bin/rails runner -e development 'puts Order.completed.where(completed_at: nil).count'` → `0`.

- [ ] **Step 8: Commit** `feat: completed_at, Order#receive, dan konfigurasi retur`.

---

### Task 2: Tombol "Pesanan Diterima" untuk pelanggan

**Files:**
- Modify: `config/routes.rb` (di dalam `resources :orders`, blok `member`), `app/controllers/orders_controller.rb`, `app/views/orders/show.html.erb`
- Test: `test/controllers/orders_controller_test.rb`

**Interfaces:**
- Consumes: `Order#receive` (Task 1).
- Produces: route `PATCH /orders/:id/receive` (helper `receive_order_path(order)`); `OrdersController#receive`: pesanan dicari lewat `current_user.orders.find`; sukses → redirect ke `order_path` dengan notice `"Pesanan diterima. Terima kasih!"`; gagal → redirect dengan alert `"Pesanan ini tidak bisa diselesaikan."`.

- [ ] **Step 1: Tulis tes gagal** (tes controller memakai `sign_in_as`, pesanan `:shipped`):
  - `"pelanggan menyelesaikan pesanan yang sudah dikirim"`: `patch receive_order_path`, redirect ke `order_path`, `flash[:notice]` persis teks di atas, pesanan `completed` dan `completed_at` terisi.
  - `"menekan dua kali tidak error dan tidak mengubah waktu"`: kedua redirect ke `order_path`, kedua kali tanpa 500, `completed_at` sama dengan setelah pertama, `flash[:alert]` pada kedua.
  - `"pesanan milik orang lain tidak ditemukan"`: `assert_response :not_found`, pesanan tetap `shipped`.
  - `"pesanan yang belum dikirim tidak bisa diselesaikan"`: untuk `paid`, alert persis teks di atas.
  - `"tanpa login diarahkan ke halaman login"`.
  - `"halaman pesanan shipped menampilkan tombol Pesanan Diterima"` dan `"halaman pesanan paid atau completed tidak menampilkannya"` (`assert_select "button, input[type=submit]", text: /Pesanan Diterima/`).
  - `"halaman pesanan completed menampilkan tanggal diterima"`: teks `"Diterima"` dan tanggal `completed_at` berformat `%d-%m-%Y`.

- [ ] **Step 2: Jalankan** `bin/rails test test/controllers/orders_controller_test.rb` → FAIL.

- [ ] **Step 3: Implementasi** route, action `receive`, dan tampilan. Tombol memakai `button_to ... method: :patch` dengan `turbo_confirm` ("Pastikan barang sudah kamu terima. Lanjutkan?"). Baris tanggal "Diterima: ..." hanya untuk pesanan `completed` yang `completed_at`-nya terisi.

- [ ] **Step 4: Jalankan** tes Step 2 → PASS; `bin/rails test` → angka sama dengan baseline.

- [ ] **Step 5: Commit** `feat: pelanggan bisa menyelesaikan pesanan dengan tombol Pesanan Diterima`.

---

### Task 3: Penyelesaian otomatis

**Files:**
- Create: `app/jobs/auto_complete_shipped_orders_job.rb`
- Modify: `app/models/order.rb` (scope baru), `config/recurring.yml`
- Test: `test/jobs/auto_complete_shipped_orders_job_test.rb`, `test/models/order_test.rb`, `test/config/recurring_config_test.rb`

**Interfaces:**
- Consumes: `Order#complete` (Task 1), `Rails.configuration.x.returns.auto_complete_days` (Task 1).
- Produces: `Order.auto_completable` (scope): `shipped` dengan `shipped_at` lebih tua dari `auto_complete_days` hari; `AutoCompleteShippedOrdersJob#perform` (queue `default`).

- [ ] **Step 1: Tulis tes gagal.**
  - Scope: pesanan `shipped` dengan `shipped_at: 8.days.ago` termasuk; `6.days.ago` tidak; `shipped` tanpa `shipped_at` tidak; `paid` dan `completed` tidak.
  - Job: pesanan lewat batas menjadi `completed` dengan `completed_at` terisi; pesanan yang belum lewat batas tidak berubah; **satu pesanan yang tidak valid** (`update_columns(recipient_name: "")` membuat `update!` gagal) tidak menghentikan pesanan lain: pesanan valid tetap selesai dan pesanan tidak valid tetap `shipped`; menjalankan job dua kali tidak mengubah `completed_at` pesanan yang sudah selesai.
  - Config: `YAML.load_file("config/recurring.yml")["production"]` memuat satu entri dengan `class: AutoCompleteShippedOrdersJob` dan jadwal `every hour`.

- [ ] **Step 2: Jalankan** ketiga berkas tes → FAIL.

- [ ] **Step 3: Implementasi** scope, job (pola `ExpireUnpaidOrdersJob`: `find_each`, `order.complete`, `rescue => e` mencatat `Rails.logger.error("Gagal menyelesaikan pesanan #{order.id}: #{e.message}")`), dan entri `auto_complete_shipped_orders` di bagian `production` `recurring.yml` (`schedule: every hour`).

- [ ] **Step 4: Jalankan** tes Step 1 → PASS; `bin/rails test` → angka sama dengan baseline.

- [ ] **Step 5: Percobaan manual** (development, server menyala): ubah `shipped_at` satu pesanan `shipped` jadi 8 hari lalu lewat `bin/rails runner`, jalankan `bin/rails runner 'AutoCompleteShippedOrdersJob.perform_now'`, muat ulang halaman pesanan: statusnya "Selesai" dengan tanggal diterima.

- [ ] **Step 6: Commit** `feat: pesanan dikirim selesai otomatis setelah batas waktu`.

---

## Self-review

- **Cakupan spec 5.1:** `completed_at` (Task 1), `Order#receive` dan `complete` (Task 1), tombol pelanggan (Task 2), job otomatis dan jadwal (Task 3), konfigurasi (Task 1). Konfigurasi `window_days` dan `ship_back_days` baru dipakai tahap 2 dan 4, tapi disiapkan di sini supaya satu tempat.
- **Konsistensi nama:** `Order#receive`, `Order#complete`, `Order.auto_completable`, `receive_order_path`, `Rails.configuration.x.returns.auto_complete_days` dipakai sama di semua task.
- **Urutan:** Task 2 dan 3 memakai `Order#receive` dan `complete` dari Task 1.
