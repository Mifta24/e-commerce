# Retur Tahap 3: Admin Menyetujui atau Menolak, Pelanggan Membatalkan Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Admin memutuskan permintaan retur (setuju atau tolak dengan alasan), pelanggan bisa membatalkan permintaannya sendiri, dan kedua pihak melihat status serta langkah berikutnya, tanpa ada uang atau stok yang bergerak.

**Architecture:** Tiga transisi (`approve`, `reject`, `cancel`) hidup di `ReturnRequest`, masing-masing di dalam `with_lock` dengan pengecekan status asal di dalam kunci dan mengembalikan Boolean, mengikuti `Order#ship`/`Order#complete`. Controller admin dan pelanggan hanya memanggil method itu dan menerjemahkan hasilnya ke pesan. Admin bertindak dari halaman pesanan (spec 5.7); daftar admin baru di tahap 6.

**Tech Stack:** Rails 8.1, PostgreSQL, Minitest.

**Spec:** `docs/superpowers/specs/2026-12-01-retur-refund-design.md` (bagian 5.2 transisi `requested -> approved/rejected/canceled` dan `approved -> canceled`, 5.7, tahap 3 di bagian 8). Resi balik, pemeriksaan barang, stok, refund, dan kedaluwarsa (tahap 4 sampai 6) bukan bagian rencana ini.

## Global Constraints

- Teks UI dan komentar berbahasa Indonesia; kelas dan method berbahasa Inggris seperti di spec.
- Transisi sah tahap ini, dan hanya ini: `requested -> approved`, `requested -> rejected`, `requested -> canceled`, `approved -> canceled`. `rejected` dan `canceled` tidak punya transisi keluar.
- `approve` mengisi `approved_at` dan `ship_back_deadline = approved_at + Rails.configuration.x.returns.ship_back_days.days`. **Keputusan pengusul:** `resolved_at` diisi saat permintaan berakhir (`rejected`, `canceled`), tidak saat `approved`.
- `admin_note` terlihat pelanggan; **wajib saat menolak, opsional saat menyetujui**. `internal_note` opsional dan hanya admin yang melihatnya.
- Tahap ini tidak membuat `Refund`, tidak mengubah stok, dan tidak mengubah status `Order` (invarian 1, 2, 7 di spec).
- Aksi admin lewat namespace `admin` yang sudah memakai `Admin::BaseController#require_admin`; non-admin dialihkan ke `root_path` dengan alert `"Anda tidak punya akses."`.
- Baseline suite saat rencana ini ditulis: `bin/rails test` = 325 runs, 11 failures, 36 errors. Jangan diperbaiki dan jangan ditambah.
- Pembagian kerja: tes ditulis dan divalidasi dengan implementasi acuan di salinan terpisah (git worktree dengan database sendiri), kode aplikasi ditulis pemilik proyek, dan pemilik yang commit.
- Awas nama berkas: Rails mencari `return_requests_controller.rb` (dengan garis bawah). Generator tahap 2 salah menamai satu berkas; periksa `ls app/controllers app/helpers` sebelum menjalankan tes.

## Review Focus

1. Admin menekan "Setujui" dua kali, atau menyetujui permintaan yang sudah dibatalkan pelanggan: aksi kedua gagal dengan pesan dan `ship_back_deadline` tidak bergeser (Task 1 dan 2).
2. Admin menolak tanpa catatan atau dengan catatan berisi spasi saja: ditolak dan permintaan tetap `requested` (Task 1 dan 2).
3. Pelanggan membatalkan permintaan yang sudah ditolak, yang milik orang lain, atau saat tidak ada permintaan: tidak ada perubahan; milik orang lain 404 (Task 3).
4. Pelanggan biasa memanggil `approve` atau `reject` langsung: dialihkan dan permintaan tidak berubah (Task 2).
5. `internal_note` yang terisi tidak bocor ke halaman pelanggan, dan tidak ada transisi yang membuat refund, mengubah stok, atau mengubah status pesanan (Task 1 dan 3).

---

### Task 1: Transisi `approve`, `reject`, `cancel` di model

**Files:**
- Modify: `app/models/return_request.rb`
- Test: `test/models/return_request_test.rb`

**Interfaces:**
- Consumes: `ReturnRequest` dan enum `status` (tahap 2), `Rails.configuration.x.returns.ship_back_days` (tahap 1).
- Produces (semua mengembalikan `Boolean`; pada `false`, `errors` berisi alasannya di `:base` atau `:admin_note`, dan tidak ada kolom yang berubah):
  - `ReturnRequest#approve(admin_note: nil, internal_note: nil) -> Boolean`: hanya dari `requested`; menjadi `approved`, mengisi `approved_at`, `ship_back_deadline`, `admin_note`, `internal_note`.
  - `ReturnRequest#reject(admin_note:, internal_note: nil) -> Boolean`: hanya dari `requested`; `admin_note` kosong atau spasi saja → `false` dengan error di `:admin_note` `"wajib diisi saat menolak"`; menjadi `rejected`, mengisi `resolved_at`.
  - `ReturnRequest#cancel -> Boolean`: dari `requested` atau `approved`; menjadi `canceled`, mengisi `resolved_at`.
  - Teks error status salah di `:base`: `"Permintaan ini sudah diproses."`.

- [ ] **Step 1: Tulis tes gagal** di `return_request_test.rb` (tes memakai `bangun.tap(&:save!)`; untuk status awal lain pakai `update_columns`):
  - `approve`: `"approve menyetujui permintaan dan mengisi batas kirim balik"` (status `approved`, `approved_at` dalam 5 detik, `ship_back_deadline` tepat `approved_at + 7.days`, `admin_note` tersimpan, `resolved_at` kosong); `"approve tanpa catatan boleh"`; `"approve memangkas spasi catatan dan menyimpan catatan kosong sebagai nil"`; `"approve dari status selain requested ditolak"` untuk setiap status lain (`false`, status dan kolom tidak berubah, error `"Permintaan ini sudah diproses."`).
  - `"approve dua kali: yang kedua false dan batas kirim balik tidak bergeser"` (dengan `travel_to` satu hari kemudian).
  - `reject`: `"reject menolak dengan catatan dan mengisi resolved_at"`; `"reject tanpa catatan ditolak"` untuk `nil`, `""`, dan `"   "` (`false`, tetap `requested`, error di `:admin_note`); `"reject dari status selain requested ditolak"`.
  - `cancel`: `"cancel membatalkan permintaan requested dan approved"` (kedua status); `"cancel dari rejected, canceled, dan status lain ditolak"`; `"cancel mengisi resolved_at"`.
  - `"internal_note tersimpan pada approve dan reject"`.
  - **Tanpa efek samping:** `"transisi tidak membuat refund, tidak mengubah stok, dan tidak mengubah status pesanan"`: jalankan `approve`, lalu untuk permintaan lain `reject`, dan lain lagi `cancel`; `assert_no_difference -> { Refund.count }`, `@produk.reload.stock` sama, `@order.reload.completed?`.
  - `"approve setelah dibatalkan pelanggan gagal"` (urutan nyata Review Focus 1).

- [ ] **Step 2: Jalankan** `bin/rails test test/models/return_request_test.rb` → FAIL (`NoMethodError`).

- [ ] **Step 3: Implementasi** ketiga method di `ReturnRequest`. Pola bersama: `with_lock do ... end`, cek status asal di dalam kunci (`errors.add(:base, "Permintaan ini sudah diproses.")` dan `return false` bila tidak sah), `update!` hanya kolom yang disebut di atas, `true`. Catatan: `with_lock` memuat ulang record, jadi `errors` perlu ditambahkan **sesudah** kunci (atau di dalam blok sesudah reload) supaya tidak terhapus.

- [ ] **Step 4: Jalankan** tes Step 2 → PASS; `bin/rails test` → angka sama dengan baseline.

- [ ] **Step 5: Commit** `feat: transisi approve, reject, dan cancel pada ReturnRequest`.

---

### Task 2: Admin menyetujui atau menolak

**Files:**
- Create: `app/controllers/admin/return_requests_controller.rb`, `app/helpers/return_requests_helper.rb`
- Modify: `config/routes.rb` (namespace `admin`), `app/views/admin/orders/show.html.erb`
- Test: `test/controllers/admin/return_requests_controller_test.rb`, `test/controllers/admin/orders_controller_test.rb`, `test/helpers/return_requests_helper_test.rb`

**Interfaces:**
- Consumes: `ReturnRequest#approve`, `#reject` (Task 1).
- Produces:
  - Route di `namespace :admin`: `resources :return_requests, only: [] do member { patch :approve; patch :reject } end` (helper `approve_admin_return_request_path(rr)`, `reject_admin_return_request_path(rr)`).
  - `Admin::ReturnRequestsController#approve` dan `#reject`; parameter `admin_note` dan `internal_note` (top-level, seperti `Admin::RefundsController`). Sukses → redirect ke `admin_order_path(rr.order)` dengan notice `"Permintaan pengembalian disetujui. Pelanggan diminta mengirim barang kembali."` atau `"Permintaan pengembalian ditolak."`; gagal → redirect ke halaman yang sama dengan `alert` berisi `rr.errors.full_messages.to_sentence`.
  - `ReturnRequestsHelper#return_request_status_badge(return_request) -> String` (HTML `span.badge`): label untuk **sembilan** status: `requested` "Menunggu persetujuan", `approved` "Disetujui", `shipped_back` "Barang dikirim balik", `accepted` "Diterima, dana dikembalikan", `rejected` "Ditolak", `item_rejected` "Barang tidak layak", `expired` "Kedaluwarsa", `canceled` "Dibatalkan", `not_received` "Barang tidak sampai".
  - Halaman admin pesanan: bagian `h2` "Retur" bila `@order.return_requests` ada, memuat per permintaan: badge, alasan, deskripsi, foto (tautan ke gambar, pola bukti transfer), `admin_note`, `internal_note`, `ship_back_deadline` bila ada; form dengan isian `admin_note` ("Catatan untuk pelanggan") dan `internal_note` ("Catatan internal") dan tombol "Setujui" serta "Tolak" **hanya** saat `requested`.

- [ ] **Step 1: Tulis tes gagal.**
  Controller (admin masuk lewat `sign_in_as @admin`, pesanan `:completed` lunas, permintaan lewat `buat_permintaan_retur`):
  - `"admin menyetujui permintaan"`: redirect, notice persis, `approved`, `ship_back_deadline` terisi, `admin_note` dan `internal_note` dari parameter tersimpan.
  - `"admin menolak dengan catatan"`: redirect, notice, `rejected`, `admin_note` tersimpan.
  - `"menolak tanpa catatan ditolak dengan pesan dan tidak mengubah apa pun"` (untuk `""` dan `"   "`): alert memuat `"wajib diisi saat menolak"`, tetap `requested`.
  - `"menyetujui dua kali: yang kedua ditolak dan batas kirim balik tidak berubah"`: alert `"Permintaan ini sudah diproses."`.
  - `"menyetujui permintaan yang sudah dibatalkan ditolak"`.
  - `"pelanggan biasa tidak bisa menyetujui atau menolak"`: `sign_in_as` pelanggan, `patch` approve dan reject → redirect ke `root_path`, permintaan tetap `requested` dan tanpa perubahan kolom.
  - `"tanpa login diarahkan ke halaman login"`.
  - `"permintaan yang tidak ada menghasilkan 404"` (`id` ngawur).
  - `"parameter status tidak berpengaruh"`: kirim `status: "accepted"` ke approve → tetap `approved`.
  Halaman admin pesanan:
  - `"admin melihat bagian Retur dengan alasan, deskripsi, foto, dan catatan internal"`.
  - `"tombol Setujui dan Tolak hanya muncul untuk permintaan requested"` (cek `form[action=?], [formaction=?]` dengan kedua path; untuk `approved`, `rejected`, `canceled` tidak ada).
  - `"pesanan tanpa permintaan tidak menampilkan bagian Retur"`.
  - `"permintaan yang dibatalkan tetap tampil di riwayat admin dengan badge Dibatalkan"`.
  Helper (`ActionView::TestCase`): `"setiap status punya badge"` untuk `ReturnRequest.statuses.keys` (tidak ada `KeyError`, teks sesuai tabel di atas).

- [ ] **Step 2: Jalankan** ketiga berkas tes → FAIL.

- [ ] **Step 3: Implementasi** route, controller (mencari lewat `ReturnRequest.find(params[:id])`, `params.permit(:admin_note, :internal_note)`), helper, dan bagian "Retur" di `admin/orders/show.html.erb` (letakkan setelah bagian "Pengembalian dana"). Form tunggal dengan dua tombol memakai `formaction` pada tombol "Tolak", atau dua form terpisah; keduanya lolos tes.

- [ ] **Step 4: Jalankan** tes Step 2 → PASS; `bin/rails test` → angka sama dengan baseline.

- [ ] **Step 5: Percobaan manual** (development): masuk sebagai admin, buka pesanan yang punya permintaan, coba "Tolak" tanpa catatan (pesan error), lalu "Setujui" dengan catatan; muat ulang, tombol hilang dan badge berubah.

- [ ] **Step 6: Commit** `feat: admin menyetujui atau menolak permintaan retur`.

---

### Task 3: Pelanggan membatalkan dan melihat keputusan

**Files:**
- Modify: `config/routes.rb` (di dalam `resource :return_request` milik pelanggan), `app/controllers/return_requests_controller.rb`, `app/views/orders/_return_request.html.erb`
- Test: `test/controllers/return_requests_controller_test.rb`, `test/controllers/orders_controller_test.rb`

**Interfaces:**
- Consumes: `ReturnRequest#cancel` (Task 1), `Order#active_return_request` (tahap 2).
- Produces: route `patch :cancel` di dalam `resource :return_request` (helper `cancel_order_return_request_path(order)`); `ReturnRequestsController#cancel`: pesanan dicari lewat `current_user.orders.find(params[:order_id])`, permintaan yang dibatalkan adalah `order.active_return_request`. Sukses → redirect ke `order_path` dengan notice `"Permintaan pengembalian dibatalkan."`; gagal atau tidak ada permintaan → redirect dengan alert `"Permintaan ini tidak bisa dibatalkan."`. `require_returnable` tidak berlaku untuk `cancel`.
  - Partial `orders/_return_request`: menampilkan `return_request_status_badge`; teks langkah berikutnya per status: `requested` `"Menunggu persetujuan admin."` (tetap, dipakai tes tahap 2), `approved` `"Permintaan disetujui. Kirim barang kembali sebelum %d-%m-%Y %H:%M."` dari `ship_back_deadline`, `rejected` `"Permintaan ditolak."`; untuk status yang belum punya langkah (tahap berikutnya) cukup badge. `admin_note` tampil bila ada, berlabel "Catatan toko". Tombol "Batalkan permintaan" (dengan `turbo_confirm`) hanya untuk `requested` dan `approved`. `internal_note` tidak pernah dirender.

- [ ] **Step 1: Tulis tes gagal.**
  Controller (`return_requests_controller_test.rb`):
  - `"pelanggan membatalkan permintaan requested"`: redirect ke `order_path`, notice persis, status `canceled`, `resolved_at` terisi.
  - `"pelanggan membatalkan permintaan yang sudah disetujui"`.
  - `"permintaan yang sudah ditolak tidak bisa dibatalkan"`: alert persis, status tetap `rejected`.
  - `"membatalkan dua kali: yang kedua ditolak"` (permintaan kedua tidak ada lagi → alert yang sama, tanpa error 500).
  - `"pesanan tanpa permintaan: alert, tanpa error"`.
  - `"pesanan milik orang lain menghasilkan 404 dan permintaannya tidak berubah"`.
  - `"tanpa login diarahkan ke halaman login"`.
  - `"setelah dibatalkan, pelanggan bisa mengajukan lagi"` (post baru berhasil).
  Halaman pesanan (`orders_controller_test.rb`):
  - `"permintaan requested menampilkan tombol Batalkan permintaan"`; `approved` juga; `rejected` tidak.
  - `"permintaan disetujui menampilkan batas kirim balik dan catatan toko"` (tanggal berformat `%d-%m-%Y %H:%M`, teks `"Catatan toko"`).
  - `"permintaan ditolak menampilkan alasan penolakan"`: `"Permintaan ditolak."` dan isi `admin_note`; tautan "Ajukan Pengembalian" **tidak** muncul (permintaan `rejected` masih aktif, jadi `return_blocker` terisi).
  - `"catatan internal tidak bocor setelah disetujui"`: `internal_note` terisi lewat jalur `approve` sungguhan, `assert_no_match` pada `response.body`.

- [ ] **Step 2: Jalankan** kedua berkas tes → FAIL.

- [ ] **Step 3: Implementasi** route, action `cancel` (hanya `cancel` yang melewati `set_order` tapi bukan `require_returnable`: `before_action :require_returnable, only: %i[new create]`), dan pembaruan partial.

- [ ] **Step 4: Jalankan** tes Step 2 → PASS; `bin/rails test` → angka sama dengan baseline.

- [ ] **Step 5: Percobaan manual** (development): ajukan retur sebagai pelanggan; sebagai admin setujui dengan catatan; kembali sebagai pelanggan: lihat batas kirim balik dan catatan toko, tekan "Batalkan permintaan", lalu ajukan lagi; coba juga alur "Tolak" dan pastikan alasan penolakan terlihat.

- [ ] **Step 6: Commit** `feat: pelanggan membatalkan permintaan retur dan melihat keputusan admin`.

---

## Self-review

- **Cakupan spec:** transisi 5.2 (`requested -> approved/rejected/canceled`, `approved -> canceled`) di Task 1; catatan `admin_note`/`internal_note` 5.7 di Task 1 dan 2; antarmuka admin dan pelanggan 5.7 di Task 2 dan 3. Invarian 1, 2, 7 (tanpa refund, stok, perubahan pesanan) diuji di Task 1; invarian 4 (transisi hanya dari status sah, aksi ganda tidak mengulang) di Task 1 dan 2; invarian 5 (kepemilikan dan hak admin) di Task 2 dan 3.
- **Belum dikerjakan (tahap 4 sampai 6):** status `shipped_back`, `accepted`, `item_rejected`, `not_received`, `expired`; badge dan pesan untuk status itu baru berupa label.
- **Konsistensi nama:** `approve`, `reject`, `cancel`, `ReturnRequestsHelper#return_request_status_badge`, `approve_admin_return_request_path`, `reject_admin_return_request_path`, `cancel_order_return_request_path` dipakai sama di semua task.
- **Urutan:** Task 2 dan 3 memakai transisi dari Task 1; Task 3 memakai helper badge dari Task 2.
