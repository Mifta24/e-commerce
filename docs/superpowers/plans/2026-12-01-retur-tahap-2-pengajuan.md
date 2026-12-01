# Retur Tahap 2: Pelanggan Mengajukan Retur Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Pelanggan yang sudah menerima pesanan, dalam batas waktu, bisa mengajukan retur dengan alasan, deskripsi, dan foto bukti, lalu melihat statusnya di halaman pesanan.

**Architecture:** Model baru `ReturnRequest` (pendekatan A di spec) berdiri sendiri; `Order` dan `Refund` tidak diubah perilakunya. Syarat pengajuan hidup di satu method `Order#return_blocker`, dipakai oleh validasi model (penjaga utama) dan oleh tampilan (menampilkan atau menyembunyikan tombol). Indeks unik parsial di database menjaga "satu permintaan aktif per pesanan" walau dua permintaan masuk bersamaan.

**Tech Stack:** Rails 8.1, PostgreSQL (indeks unik parsial), Active Storage, Minitest.

**Spec:** `docs/superpowers/specs/2026-12-01-retur-refund-design.md` (bagian 5.2, 5.3, 5.7 sisi pelanggan, tahap 2 di bagian 8). Persetujuan admin, pembatalan, resi, pemeriksaan, dan kedaluwarsa (tahap 3 sampai 6) bukan bagian rencana ini.

## Global Constraints

- Teks UI dan komentar berbahasa Indonesia; kelas dan method berbahasa Inggris seperti di spec.
- Enum `Order.status` tidak berubah. `Refund.request!` dan `SubmitRefundJob` tidak disentuh (baru dipakai tahap 5).
- Status `ReturnRequest` (integer): `requested` 0, `approved` 1, `shipped_back` 2, `accepted` 3, `rejected` 4, `item_rejected` 5, `expired` 6, `canceled` 7, `not_received` 8. Semua dibuat sekarang supaya migrasi tidak berubah di tahap berikutnya; tahap ini hanya menghasilkan `requested`.
- Alasan retur (daftar tetap, disimpan sebagai teks persis ini): `"Barang rusak"`, `"Tidak sesuai deskripsi"`, `"Salah kirim"`, `"Jumlah kurang"`, `"Lainnya"`.
- Foto: JPG, PNG, atau WebP; maksimal 5 MB per foto; maksimal 3 foto. **Keputusan pengusul:** minimal 1 foto wajib (spec: "lengkap dengan alasan dan foto bukti"); deskripsi wajib bila alasan `"Lainnya"`, selain itu opsional.
- Batas ajukan: `Rails.configuration.x.returns.window_days` (7) sejak `completed_at`.
- Baseline suite saat rencana ini ditulis: `bin/rails test` = 267 runs, 11 failures, 36 errors (sama seperti tahap 1). Jangan diperbaiki dan jangan ditambah.
- Pembagian kerja: tes ditulis dan divalidasi dengan implementasi acuan di salinan terpisah (git worktree dengan database sendiri), kode aplikasi ditulis pemilik proyek, dan pemilik yang commit.
- Setelah `db:migrate`, `db/schema.rb` ikut membawa tabel `conversations` dan `messages` dari database development; bersihkan sebelum commit.

## Review Focus

1. Tombol kirim ditekan dua kali atau dua tab bersamaan: hanya satu permintaan tersimpan, tanpa error 500 (Task 1 indeks, Task 3 controller).
2. Pengajuan tepat di batas waktu: sedetik sebelum 7 hari diterima, sedetik sesudahnya ditolak (Task 2).
3. Pesanan milik orang lain: 404 dan tidak ada permintaan terbentuk (Task 3).
4. Refund `failed` tidak memblokir pengajuan, refund `requested` atau `succeeded` memblokir (Task 2).
5. File bukan gambar, lebih dari 5 MB, lebih dari 3 foto, atau tanpa foto: ditolak dengan pesan dan tidak ada permintaan tersimpan (Task 1 dan 3).
6. `internal_note` tidak pernah tampil ke pelanggan, walau terisi (Task 3).

---

### Task 1: Tabel dan model `ReturnRequest`

**Files:**
- Create: `db/migrate/<ts>_create_return_requests.rb`, `app/models/return_request.rb`
- Modify: `app/models/order.rb` (asosiasi), `app/models/user.rb` (asosiasi)
- Test: `test/models/return_request_test.rb`

**Interfaces:**
- Produces:
  - Tabel `return_requests`: `order_id`, `user_id` (referensi, wajib), `status` (integer, default 0), `reason` (string, wajib), `description` (text), `admin_note` (text), `internal_note` (text), `return_courier` (string), `return_tracking_number` (string), `approved_at`, `ship_back_deadline`, `shipped_back_at`, `received_at`, `resolved_at` (datetime), `refund_id` (referensi ke `refunds`, boleh kosong), timestamps. Indeks unik parsial pada `order_id` untuk `status <> 7` bernama `index_return_requests_one_open_per_order`.
  - `ReturnRequest::REASONS` (array 5 teks di Global Constraints), enum `status` seperti di Global Constraints, `has_many_attached :photos`.
  - `Order#return_requests` (`has_many`, `dependent: :restrict_with_error`), `User#return_requests` (sama), `Order#active_return_request -> ReturnRequest | nil`: permintaan yang statusnya bukan `canceled`.

- [ ] **Step 1: Tulis tes gagal** di `return_request_test.rb` (setup: user, produk, pesanan `:completed` lewat `buat_pesanan`; helper yang membangun `ReturnRequest` valid dengan satu foto PNG kecil lewat `photos.attach(io: StringIO.new("x"), filename: "a.png", content_type: "image/png", identify: false)`):
  - `"permintaan valid tersimpan dengan status requested"`.
  - `"alasan di luar daftar ditolak"` dan `"alasan wajib"`.
  - `"deskripsi wajib bila alasan Lainnya, opsional untuk alasan lain"`.
  - Foto: `"tanpa foto ditolak"`, `"tiga foto boleh, empat ditolak"`, `"foto bertipe PDF ditolak"`, `"foto lebih dari 5 MB ditolak"` (`StringIO.new("x" * (5.megabytes + 1))`), `"foto tepat 5 MB boleh"`. Setiap penolakan: `assert_not valid?` dan pesan ada di `errors[:photos]`.
  - `"satu pesanan hanya boleh punya satu permintaan yang tidak dibatalkan"`: permintaan kedua dengan `save!` (lewati validasi dengan `save(validate: false)`) menghasilkan `ActiveRecord::RecordNotUnique`.
  - `"permintaan yang dibatalkan tidak menghalangi permintaan baru"`: pertama `update_columns(status: ReturnRequest.statuses[:canceled])`, kedua tersimpan.
  - `"active_return_request mengabaikan yang dibatalkan"`.

- [ ] **Step 2: Jalankan** `bin/rails test test/models/return_request_test.rb` → FAIL (`ReturnRequest` belum ada).

- [ ] **Step 3: Migrasi `CreateReturnRequests`** dengan kolom di atas dan indeks unik parsial `add_index :return_requests, :order_id, unique: true, where: "status <> 7", name: "index_return_requests_one_open_per_order"`. Jalankan `bin/rails db:migrate`, bersihkan `schema.rb`.

- [ ] **Step 4: Implementasi `ReturnRequest`** (`belongs_to :order`, `:user`, `:refund, optional: true`; enum, `REASONS`, `has_many_attached :photos`; validasi alasan `inclusion` dalam `REASONS`; deskripsi wajib bila `reason == "Lainnya"`; satu method validasi foto yang memeriksa jumlah 1..3, tipe, dan ukuran, menaruh pesan di `errors[:photos]`, pola `Payment#proof_must_be_valid`). Tambah asosiasi di `Order` dan `User`, dan `Order#active_return_request`.

- [ ] **Step 5: Jalankan** tes Step 2 → PASS; `bin/rails test` → angka sama dengan baseline.

- [ ] **Step 6: Commit** `feat: model ReturnRequest dengan validasi alasan dan foto`.

---

### Task 2: Syarat mengajukan retur

**Files:**
- Modify: `app/models/order.rb` (`return_blocker`), `app/models/return_request.rb` (validasi saat dibuat)
- Test: `test/models/order_test.rb`, `test/models/return_request_test.rb`

**Interfaces:**
- Consumes: `Order#completed_at`, `Rails.configuration.x.returns.window_days`, `Order#active_return_request` (Task 1), `Order#refunds`.
- Produces: `Order#return_blocker -> String | nil`: `nil` bila pesanan boleh diajukan retur, kalau tidak teks alasannya. Urutan pemeriksaan dan teks persis:
  1. bukan `completed` atau `completed_at` kosong → `"Pesanan belum diterima."`
  2. `completed_at` lebih tua dari `window_days` hari → `"Batas pengajuan pengembalian sudah lewat."`
  3. tidak ada pembayaran `confirmed` → `"Pesanan ini tidak punya pembayaran yang lunas."`
  4. ada refund `requested` atau `succeeded` → `"Dana pesanan ini sudah dikembalikan atau sedang diproses."`
  5. `active_return_request` ada → `"Pesanan ini sudah punya permintaan pengembalian."`
  Validasi `on: :create` pada `ReturnRequest`: bila `order.return_blocker` ada, error di `:base` dengan teks itu; pemilik pesanan harus sama dengan `user` (error `:base` `"Pesanan bukan milik pelanggan ini."`).

- [ ] **Step 1: Tulis tes gagal.** Di `order_test.rb` (memakai pesanan `:completed` dengan pembayaran `confirmed`, `completed_at` diatur, helper `lunasi_dengan` yang sudah ada bila cocok):
  - `"return_blocker nil untuk pesanan completed, lunas, dalam batas waktu"`.
  - Satu tes per teks 1 sampai 5 (untuk nomor 1: `shipped` dan `completed` tanpa `completed_at`).
  - **Batas waktu:** dengan `travel_to`: `completed_at = t`; pada `t + 7.days - 1.second` → `nil`; pada `t + 7.days + 1.second` → teks nomor 2.
  - `"refund failed tidak memblokir"`: refund `status: :failed` → `nil`; refund `requested` dan `succeeded` → teks nomor 4.
  - `"permintaan yang dibatalkan tidak memblokir"`.
  Di `return_request_test.rb`: `"tidak bisa dibuat untuk pesanan yang tidak memenuhi syarat"` (pesan sama dengan `return_blocker`), `"tidak bisa dibuat atas nama pelanggan lain"`, dan validasi syarat tidak berlaku saat `update` (permintaan lama tetap bisa diubah statusnya walau batas waktu lewat, supaya tahap 3 sampai 6 berfungsi).

- [ ] **Step 2: Jalankan** kedua berkas tes → FAIL.

- [ ] **Step 3: Implementasi** `Order#return_blocker` (urutan di atas) dan validasi `on: :create` di `ReturnRequest`.

- [ ] **Step 4: Jalankan** tes Step 2 → PASS; `bin/rails test` → angka sama dengan baseline.

- [ ] **Step 5: Commit** `feat: syarat pengajuan retur di Order#return_blocker`.

---

### Task 3: Formulir dan tampilan pelanggan

**Files:**
- Create: `app/controllers/return_requests_controller.rb`, `app/views/return_requests/new.html.erb`, `app/views/orders/_return_request.html.erb`
- Modify: `config/routes.rb` (dalam `resources :orders`), `app/views/orders/show.html.erb`
- Test: `test/controllers/return_requests_controller_test.rb`, `test/controllers/orders_controller_test.rb`

**Interfaces:**
- Consumes: `ReturnRequest` dan `REASONS` (Task 1), `Order#return_blocker` (Task 2).
- Produces: route `resource :return_request, only: %i[new create]` di dalam `resources :orders` (helper `new_order_return_request_path(order)`, `order_return_request_path(order)`); `ReturnRequestsController#new` dan `#create`; pesanan dicari lewat `current_user.orders.find(params[:order_id])`.
  - `new`: bila `return_blocker` ada → redirect ke `order_path` dengan `alert` berisi teks itu.
  - `create` sukses → redirect ke `order_path`, `notice` `"Permintaan pengembalian terkirim. Mohon tunggu persetujuan admin."`. Gagal validasi → render `new` dengan status `422` dan pesan error. Bila `ActiveRecord::RecordNotUnique` (dua kirim bersamaan) → redirect ke `order_path` dengan `alert` `"Pesanan ini sudah punya permintaan pengembalian."`.
  - Parameter yang diizinkan: `reason`, `description`, `photos: []`; `user` dan `status` tidak pernah dari parameter.
  - Halaman pesanan: tautan "Ajukan Pengembalian" bila `return_blocker` nil; bagian "Pengembalian barang" (partial `_return_request`) bila `active_return_request` ada, berisi status `requested` sebagai teks "Menunggu persetujuan admin.", alasan, dan deskripsi. `internal_note` tidak pernah dirender.

- [ ] **Step 1: Tulis tes gagal** (`return_requests_controller_test.rb`, pesanan `:completed` lunas milik `@user`, `sign_in_as`; foto lewat `Rack::Test::UploadedFile.new(StringIO.new("x"), "image/png", original_filename: "a.png")`):
  - `"formulir tampil untuk pesanan yang memenuhi syarat"` (`assert_select "form"`, daftar alasan lengkap).
  - `"formulir ditolak untuk pesanan yang tidak memenuhi syarat"`: redirect ke `order_path` dengan alert `"Batas pengajuan pengembalian sudah lewat."` (pesanan 8 hari lalu).
  - `"pelanggan mengajukan retur dengan foto"`: `assert_difference -> { ReturnRequest.count }, 1`, redirect, notice persis, status `requested`, `user` adalah `@user`, foto terlampir.
  - `"alasan kosong, tanpa foto, atau foto bukan gambar menampilkan error dan tidak menyimpan"`: respons `422`, `assert_no_difference`, pesan error terlihat.
  - `"status dan pelanggan tidak bisa diatur lewat parameter"`: kirim `status: "accepted"` dan `user_id: @lain.id` → permintaan tersimpan `requested` milik `@user`.
  - `"pesanan milik orang lain tidak ditemukan"`: `:not_found` untuk `new` dan `create`, tanpa permintaan baru.
  - `"mengirim dua kali tidak membuat dua permintaan"`: kirim kedua redirect dengan alert `"Pesanan ini sudah punya permintaan pengembalian."`, `ReturnRequest.count` tetap 1. Jalur `RecordNotUnique` (dua permintaan lolos validasi bersamaan) tidak bisa dipicu tanpa stub; penjaganya dibuktikan oleh tes indeks di Task 1, dan `rescue` di controller dicek dengan membaca kode saat review.
  - `"tanpa login diarahkan ke halaman login"`.
  Di `orders_controller_test.rb`: tautan "Ajukan Pengembalian" muncul untuk pesanan yang memenuhi syarat dan tidak untuk pesanan `shipped`, `completed` di luar batas, atau yang sudah punya permintaan; bagian "Pengembalian barang" tampil dengan teks `"Menunggu persetujuan admin."`; `internal_note` yang terisi (`update_columns`) tidak ada di `response.body`; pesanan tanpa permintaan tidak menampilkan bagian itu; permintaan `canceled` tidak ditampilkan dan tautan ajukan muncul lagi.

- [ ] **Step 2: Jalankan** kedua berkas tes → FAIL.

- [ ] **Step 3: Implementasi** route, controller, tampilan formulir (`form_with model: [@order, @return_request]`, pilihan alasan dari `ReturnRequest::REASONS`, `file_field :photos, multiple: true, accept: "image/jpeg,image/png,image/webp"`), partial, dan penyisipan di `orders/show.html.erb`.

- [ ] **Step 4: Jalankan** tes Step 2 → PASS; `bin/rails test` → angka sama dengan baseline.

- [ ] **Step 5: Percobaan manual** (development): ubah satu pesanan `shipped` menjadi `completed` lewat tombol "Pesanan Diterima", buka halamannya, ajukan retur dengan foto, pastikan bagian "Pengembalian barang" muncul dan tautan ajukan hilang; coba kirim tanpa foto dan dengan berkas PDF.

- [ ] **Step 6: Commit** `feat: pelanggan bisa mengajukan retur dengan foto bukti`.

---

## Self-review

- **Cakupan spec:** 5.2 (kolom, status, indeks, alasan, foto) di Task 1; 5.3 (syarat) di Task 2; 5.7 sisi pelanggan untuk pengajuan dan tampilan status di Task 3. Invarian 3 (satu permintaan non-`canceled`) diuji di Task 1 dan Task 3; invarian 5 (kepemilikan) di Task 2 dan 3. Invarian 1, 2, 4, 6, 7 menyangkut tahap 3 sampai 5.
- **Kolom yang disiapkan tapi belum dipakai:** `admin_note`, `internal_note`, `return_courier`, `return_tracking_number`, `approved_at`, `ship_back_deadline`, `shipped_back_at`, `received_at`, `resolved_at`, `refund_id`, dan enam status lain. Sengaja dibuat sekarang supaya tahap berikutnya tidak perlu migrasi ulang atas tabel yang sudah berisi data.
- **Konsistensi nama:** `Order#return_blocker`, `Order#active_return_request`, `ReturnRequest::REASONS`, `new_order_return_request_path` dipakai sama di semua task.
- **Urutan:** Task 2 memakai asosiasi dari Task 1; Task 3 memakai keduanya.
