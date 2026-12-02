# Retur Tahap 6: Kedaluwarsa Otomatis dan Daftar Admin Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Permintaan retur yang disetujui tetapi tidak dikirim balik sebelum batas waktu menjadi `expired` dengan sendirinya, dan admin punya satu halaman daftar semua permintaan retur dengan filter status serta penanda jumlah yang menunggu tindakan.

**Architecture:** Satu transisi baru `ReturnRequest#expire` (memakai `transisi` yang sudah ada) dipanggil oleh `ExpireReturnRequestsJob`, mengikuti pola `AutoCompleteShippedOrdersJob` (cari lewat scope, proses satu per satu, rescue per permintaan). Daftar admin adalah halaman index biasa di `Admin::ReturnRequestsController` dengan filter status dan paginasi, mengikuti pola `Admin::OrdersController#index`.

**Tech Stack:** Rails 8.1, PostgreSQL, Solid Queue, Kaminari, Minitest.

**Spec:** `docs/superpowers/specs/2026-12-01-retur-refund-design.md` (bagian 5.5, 5.7 sisi admin, tahap 6 di bagian 8, invarian 4). Ini tahap terakhir; sesudahnya fitur retur lengkap.

## Global Constraints

- Teks UI dan komentar berbahasa Indonesia; kelas dan method berbahasa Inggris seperti di spec.
- Satu-satunya transisi baru: `approved -> expired`. `expired` tidak punya transisi keluar. **Keputusan pengusul:** `expired` bersifat final seperti `rejected`: pesanan itu tidak bisa diajukan retur lagi (hanya `canceled` yang membebaskan pesanan, sesuai spec 5.2).
- Batas kedaluwarsa konsisten dengan `ship_back`: resi masih diterima **tepat** pada `ship_back_deadline`, jadi permintaan baru kedaluwarsa bila `ship_back_deadline` **lebih tua dari sekarang** (`ship_back_deadline < Time.current`).
- `expire` mengisi `resolved_at`; tidak mengisi `admin_note`, tidak membuat refund, tidak mengubah stok, dan tidak mengubah status `Order` (invarian 7).
- `config/recurring.yml` hanya berlaku di production; di development job dijalankan manual dengan `bin/rails runner 'ExpireReturnRequestsJob.perform_now'`.
- Baseline suite saat rencana ini ditulis: `bin/rails test` = 467 runs, 11 failures, 36 errors. Jangan diperbaiki dan jangan ditambah.
- **Aturan tes:** untuk menegaskan sebuah teks **tidak** ada di halaman, pakai `assert_no_match(/teks/, response.body)`, bukan `assert_select "body", text: /.../, count: 0` (selalu lolos). Cek nama tes kembar (`grep -o '^  test "[^"]*"' berkas | sort | uniq -d`) sebelum menjalankan; Rails menolak memuat berkas dengan dua tes bernama sama.
- Pembagian kerja: tes ditulis dan divalidasi dengan implementasi acuan di salinan terpisah (git worktree dengan database sendiri), kode aplikasi ditulis pemilik proyek, dan pemilik yang commit. Periksa nama berkas hasil generator dan posisi `private` (semua action di atasnya).

## Review Focus

1. Pelanggan mengirim resi pada saat job berjalan (objek basi): tepat satu yang menang, dan permintaan tidak pernah berakhir `expired` sesudah `shipped_back` (Task 1).
2. Tepat pada `ship_back_deadline` permintaan belum kedaluwarsa; sedetik sesudahnya kedaluwarsa (Task 1).
3. Satu permintaan yang gagal diproses tidak menghentikan yang lain, dan menjalankan job dua kali tidak mengubah `resolved_at` (Task 1).
4. Kedaluwarsa tidak membuat refund, tidak mengubah stok atau status pesanan, dan pelanggan melihat teks yang jelas serta tidak ditawari pengajuan ulang (Task 1).
5. Daftar admin: nilai filter yang tidak dikenal, halaman di luar jangkauan, pelanggan biasa, dan tanpa login (Task 2).

---

### Task 1: Kedaluwarsa otomatis

**Files:**
- Create: `app/jobs/expire_return_requests_job.rb`
- Modify: `app/models/return_request.rb`, `config/recurring.yml`, `app/views/orders/_return_request.html.erb`
- Test: `test/models/return_request_test.rb`, `test/jobs/expire_return_requests_job_test.rb`, `test/config/recurring_config_test.rb`, `test/controllers/orders_controller_test.rb`

**Interfaces:**
- Consumes: `ReturnRequest#transisi`, `ship_back_deadline` (diisi `approve`), `ReturnRequest#ship_back` (tahap 4).
- Produces:
  - `ReturnRequest.expirable` (scope): status `approved` dan `ship_back_deadline` lebih tua dari `Time.current`.
  - `ReturnRequest#expire -> Boolean`: hanya dari `approved` dan hanya bila `ship_back_deadline < Time.current` **dibaca di dalam kunci**; sukses → status `expired`, `resolved_at` sekarang. Status asal salah → `"Permintaan ini sudah diproses."` di `:base`; batas belum lewat → `"Batas kirim balik belum lewat."` di `:base`; pada `false` tidak ada kolom yang berubah.
  - `ExpireReturnRequestsJob#perform` (queue `default`): untuk setiap `ReturnRequest.expirable` (`find_each`) memanggil `expire`; `rescue => e` per permintaan mencatat `Rails.logger.error("Gagal mengubah permintaan retur menjadi kedaluwarsa #{id}: #{e.message}")` dan melanjutkan.
  - Entri `expire_return_requests` di bagian `production` `recurring.yml`: `class: ExpireReturnRequestsJob`, `schedule: every hour`.
  - Partial pelanggan: untuk `expired`, teks tebal `"Permintaan kedaluwarsa karena barang tidak dikirim balik sebelum batas waktu."`; tanpa tombol aksi apa pun dan tanpa tautan "Ajukan Pengembalian".

- [ ] **Step 1: Tulis tes gagal.**
  Model (`return_request_test.rb`, permintaan `approved` dengan `ship_back_deadline` diatur lewat `travel_to` atau `update_columns`):
  - Scope: `"expirable memuat permintaan approved yang batasnya sudah lewat"`; `"tidak memuat yang batasnya belum lewat"`; **tepat pada batas** (`travel_to(deadline)`) tidak memuat, `travel_to(deadline + 1.second)` memuat; `"tidak memuat status selain approved"` (setiap status lain dengan batas yang sudah lewat, termasuk `shipped_back`).
  - `expire`: `"expire mengubah approved yang terlambat menjadi expired dan mengisi resolved_at"`; `"expire sebelum batas ditolak"` (`false`, error persis, tetap `approved`); `"expire tepat pada batas ditolak"`; `"expire dari status selain approved ditolak"` untuk setiap status lain (`"Permintaan ini sudah diproses."`); `"expire tidak mengisi catatan, tidak membuat refund, tidak mengubah stok atau status pesanan"`.
  - Balapan: `"objek basi: job tidak bisa meng-expire permintaan yang baru dikirim balik"` (dua objek dari baris yang sama; yang satu `ship_back` tepat sebelum batas lewat atau lewat `update` status lalu waktu dimajukan; yang basi `expire` → `false`, status tetap `shipped_back`); `"objek basi: resi sesudah expire ditolak"` (`ship_back` dari objek basi setelah `expire` → `false`, status `expired`, kolom resi kosong).
  - `"dari expired tidak ada transisi keluar"`: `cancel`, `approve`, `reject(admin_note: "x")`, `ship_back`, `accept`, `reject_item`, `mark_not_received` semuanya `false`.
  - `"pesanan dengan permintaan expired tidak bisa diajukan retur lagi"`: `order.return_blocker` bernilai `"Pesanan ini sudah punya permintaan pengembalian."`.
  Job (`expire_return_requests_job_test.rb`, `ActiveJob::TestCase`): `"permintaan lewat batas menjadi expired"`; `"permintaan yang belum lewat batas tidak berubah"`; `"permintaan shipped_back yang batasnya lewat tidak disentuh"`; `"satu permintaan yang gagal diproses tidak menghentikan yang lain"` (permintaan pertama dibuat tidak valid dengan `photos.purge` supaya `update!` gagal, kedua valid; keduanya diproses dalam satu run, yang valid `expired`, yang rusak tetap `approved`, tidak ada exception keluar dari `perform_now`); `"menjalankan job dua kali tidak mengubah resolved_at"`; `"job tidak membuat refund dan tidak mengubah stok atau status pesanan"`; `"job berjalan di antrean default"`.
  Config (`recurring_config_test.rb`): satu entri production dengan `class: ExpireReturnRequestsJob` dan `schedule: every hour`.
  Halaman pesanan (`orders_controller_test.rb`): permintaan `expired` menampilkan teks persis di atas; tidak ada tombol "Batalkan permintaan", form resi, atau tautan "Ajukan Pengembalian" (`assert_no_match`/`assert_select ... count: 0` pada elemen non-`body`); `internal_note` yang terisi tidak bocor.

- [ ] **Step 2: Jalankan** keempat berkas tes → FAIL.

- [ ] **Step 3: Implementasi** scope, `expire` (memakai `transisi(dari: %i[approved])`; syarat batas dicek di dalam blok dengan pola `next false` seperti `ship_back`), job, entri `recurring.yml`, dan cabang `expired` di partial.

- [ ] **Step 4: Jalankan** tes Step 2 → PASS; `bin/rails test` → angka sama dengan baseline.

- [ ] **Step 5: Percobaan manual** (development): setujui satu permintaan, majukan batasnya (`bin/rails runner 'ReturnRequest.approved.last.update_columns(ship_back_deadline: 1.hour.ago)'`), jalankan `bin/rails runner 'ExpireReturnRequestsJob.perform_now'`, muat ulang halaman pesanan pelanggan: teks kedaluwarsa tampil dan tidak ada tombol aksi.

- [ ] **Step 6: Commit** `feat: permintaan retur kedaluwarsa otomatis bila tidak dikirim balik`.

---

### Task 2: Daftar permintaan retur untuk admin

**Files:**
- Modify: `config/routes.rb` (namespace `admin`), `app/controllers/admin/return_requests_controller.rb`, `app/models/return_request.rb` (scope), `app/views/admin/shared/_sidebar.html.erb`
- Create: `app/views/admin/return_requests/index.html.erb`
- Test: `test/controllers/admin/return_requests_controller_test.rb`, `test/models/return_request_test.rb`

**Interfaces:**
- Consumes: `ReturnRequest` dan enum `status`, `return_request_status_badge` (tahap 3), `admin_nav_link` (`badge:`).
- Produces:
  - `ReturnRequest.menunggu_admin` (scope): status `requested` atau `shipped_back` (dua status yang menunggu keputusan admin).
  - Route `resources :return_requests, only: :index` (menggantikan `only: []`) sehingga `admin_return_requests_path` ada, dengan route `member` yang sudah ada tetap.
  - `Admin::ReturnRequestsController#index`: parameter `status` (hanya nilai dari `ReturnRequest.statuses.keys` yang dipakai; nilai lain diabaikan dan semua ditampilkan), urutan terbaru dulu (`created_at DESC, id DESC`), paginasi 20 per halaman (`.page(params[:page]).per(20)`), `includes(:order, :user)`. `set_return_request` tidak berlaku untuk `index`.
  - Halaman `admin/return_requests/index`: judul `h1` "Permintaan Retur", jumlah total di `eyebrow`, deretan tautan filter (satu "Semua" plus satu per status memakai label dari helper badge), tabel dengan kolom nomor permintaan, pesanan (`#<id>`), pelanggan, alasan, status (badge), tanggal diajukan, dan tautan "Lihat" ke `admin_order_path(order)`; pesan "Belum ada permintaan retur." bila kosong; navigasi halaman.
  - Sidebar: tautan "Retur" ke `admin_return_requests_path`, aktif bila `controller_path == "admin/return_requests"`, dengan `badge:` berisi `ReturnRequest.menunggu_admin.count`.

- [ ] **Step 1: Tulis tes gagal.**
  Model: `"menunggu_admin memuat requested dan shipped_back saja"` (satu permintaan tiap status; hanya dua itu).
  Controller (`admin/return_requests_controller_test.rb`, admin masuk; beberapa pesanan dengan permintaan berstatus berbeda):
  - `"admin melihat daftar semua permintaan retur"`: `assert_response :success`, `h1` "Permintaan Retur", nomor pesanan dan nama pelanggan tiap permintaan muncul, tautan "Lihat" menuju `admin_order_path`.
  - `"filter status hanya menampilkan permintaan berstatus itu"`: untuk setiap status, daftar hanya memuat permintaan status itu (cek nomor pesanan milik status lain tidak ada lewat `assert_no_match` pada `response.body`).
  - `"filter yang tidak dikenal diabaikan dan menampilkan semua"` (`status=ngawur`, juga `status[]=x`, tanpa error 500).
  - `"urutan terbaru dulu"`: permintaan terbaru muncul sebelum yang lama.
  - `"paginasi 20 per halaman"`: 21 permintaan; halaman 1 memuat 20 baris, halaman 2 memuat 1; halaman 99 tidak error (kosong atau halaman terakhir, tanpa 500).
  - `"daftar kosong menampilkan keterangan"`: `"Belum ada permintaan retur."`.
  - `"catatan internal tidak tampil di daftar"` (`assert_no_match`).
  - `"pelanggan biasa dialihkan ke root_path"` dan `"tanpa login diarahkan ke halaman login"` untuk `index`.
  - Sidebar: `"sidebar menampilkan tautan Retur dengan jumlah yang menunggu tindakan"` (dua requested dan satu shipped_back dan satu approved: lencana `3`); `"tanpa permintaan yang menunggu, lencana tidak tampil"`; tautan aktif di halaman daftar (`a.nav-link.active` memuat "Retur").

- [ ] **Step 2: Jalankan** kedua berkas tes → FAIL.

- [ ] **Step 3: Implementasi** route, scope, action `index` (di atas `private`), tampilan, dan tautan sidebar. Pola tampilan: salin struktur `admin/orders/index.html.erb` (filter-pill, tabel, `paginate`).

- [ ] **Step 4: Jalankan** tes Step 2 → PASS; `bin/rails test` → angka sama dengan baseline.

- [ ] **Step 5: Percobaan manual** (development): buka menu "Retur" di sidebar, coba tiap filter, pastikan lencana sama dengan jumlah permintaan yang perlu ditindak, klik "Lihat" dan lanjutkan ke halaman pesanan.

- [ ] **Step 6: Commit** `feat: daftar permintaan retur untuk admin dengan filter status`.

---

## Self-review

- **Cakupan spec:** 5.5 (job kedaluwarsa, `recurring.yml`, jalankan manual di development) di Task 1; 5.7 sisi admin ("daftar permintaan retur dengan filter status") di Task 2; invarian 4 (tanpa transisi keluar dari `expired`) dan 7 (status pesanan tidak berubah) di Task 1. Dengan tahap ini enam tahap di spec bagian 8 selesai.
- **Keputusan pengusul yang perlu dikonfirmasi:** `expired` final seperti `rejected` (pesanan tidak bisa diajukan retur lagi); resi masih diterima tepat pada batas; `expire` tidak mengisi catatan admin; lencana sidebar menghitung `requested` dan `shipped_back`; paginasi 20 per halaman seperti daftar pesanan; tidak ada pencarian teks di daftar (di luar spec).
- **Konsistensi nama:** `ReturnRequest.expirable`, `#expire`, `ExpireReturnRequestsJob`, `ReturnRequest.menunggu_admin`, `admin_return_requests_path` dipakai sama di semua task.
- **Urutan:** Task 1 dan 2 tidak saling bergantung; urutan dipilih supaya yang menyentuh perilaku (kedaluwarsa) lebih dulu dan yang murni tampilan (daftar) belakangan.
