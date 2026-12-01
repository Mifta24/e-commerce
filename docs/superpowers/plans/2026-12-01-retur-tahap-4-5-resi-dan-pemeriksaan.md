# Retur Tahap 4 dan 5: Resi Kirim Balik dan Pemeriksaan Barang Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Pelanggan yang permintaannya disetujui mengisi kurir dan nomor resi pengiriman balik; admin memeriksa barang yang tiba lalu memutuskan layak (stok bertambah sekali dan refund dibuat), tidak layak, atau tidak sampai; pesanan yang direfund tidak lagi dihitung sebagai penjualan.

**Architecture:** Empat transisi baru di `ReturnRequest` memakai method `transisi` (kunci baris plus cek status di dalam kunci) yang sudah ada: `ship_back` (pelanggan) dan `accept`, `reject_item`, `mark_not_received` (admin), semuanya hanya dari status asal yang sah. `accept` adalah satu-satunya tempat stok dan uang bergerak: dalam satu transaksi dengan kunci pesanan ia menambah stok tiap barang dan memanggil `Refund.request!` yang sudah ada; pengiriman refund ke gateway dijadwalkan sesudah kunci dilepas, seperti `Order#cancel`. Laporan penjualan diubah di satu tempat (`Order.laku` dan `User.dengan_statistik`) supaya dasbor, produk terlaris, dan total belanja pelanggan selalu sama.

**Tech Stack:** Rails 8.1, PostgreSQL, Solid Queue, Minitest.

**Spec:** `docs/superpowers/specs/2026-12-01-retur-refund-design.md` (bagian 5.2 transisi `approved -> shipped_back -> accepted/item_rejected/not_received`, 5.4, 5.6, 5.7, tahap 4 dan 5 di bagian 8, invarian 1, 2, 4, 6, 7). Kedaluwarsa otomatis dan daftar admin (tahap 6) bukan bagian rencana ini.

## Global Constraints

- Teks UI dan komentar berbahasa Indonesia; kelas dan method berbahasa Inggris seperti di spec.
- Transisi sah yang ditambahkan, dan hanya ini: `approved -> shipped_back`; `shipped_back -> accepted`; `shipped_back -> item_rejected`; `shipped_back -> not_received`. `accepted`, `item_rejected`, `not_received` tidak punya transisi keluar.
- Kurir kirim balik dipilih dari `Order::COURIERS`; nomor resi wajib (dipangkas spasinya). Resi hanya diterima sebelum `ship_back_deadline`.
- Ketiga keputusan pemeriksaan **mewajibkan** `admin_note` (terlihat pelanggan); `internal_note` opsional dan hanya admin yang melihatnya.
- `received_at` diisi pada `accepted` dan `item_rejected` (barang tiba); **tidak** pada `not_received`. `resolved_at` diisi pada ketiganya. `shipped_back_at` diisi saat resi dikirim.
- Hanya `accept` yang mengubah stok dan membuat refund. Refund memakai `Refund.request!(payment:, reason: "Retur disetujui")` dengan pembayaran `confirmed` milik pesanan, dan `SubmitRefundJob` hanya dijadwalkan bila `payment.gateway?`; refund transfer manual diselesaikan admin lewat `Admin::RefundsController#complete` yang sudah ada.
- Status `Order` tidak pernah berubah oleh retur (invarian 7). `Order.statuses`, `Refund`, dan `SubmitRefundJob` tidak diubah perilakunya.
- Pesanan yang punya refund `requested` atau `succeeded` tidak masuk `Order.laku` dan tidak masuk `User#total_belanja`; refund `failed` tidak mengecualikan. `jumlah_pesanan` pelanggan tetap menghitung semua pesanan.
- Baseline suite saat rencana ini ditulis: `bin/rails test` = 375 runs, 11 failures, 36 errors. Jangan diperbaiki dan jangan ditambah.
- **Aturan tes:** untuk menegaskan sebuah teks **tidak** ada di halaman, pakai `assert_no_match(/teks/, response.body)`. Jangan pakai `assert_select "body", text: /.../, count: 0`: kombinasi itu selalu lolos walau teksnya ada.
- Pembagian kerja: tes ditulis dan divalidasi dengan implementasi acuan di salinan terpisah (git worktree dengan database sendiri), kode aplikasi ditulis pemilik proyek, dan pemilik yang commit. Periksa nama berkas hasil generator (`ls app/controllers app/helpers`): Rails mencari `return_requests_controller.rb` dan `return_requests_helper.rb` dengan garis bawah dan bentuk jamak.

## Review Focus

1. Admin menekan "Layak" dua kali, atau dua admin bersamaan (objek basi): stok bertambah satu kali dan hanya ada satu refund (Task 2).
2. Pesanan tidak punya pembayaran `confirmed` saat "Layak": keputusan ditolak seluruhnya, stok tidak berubah (Task 2).
3. Sudah ada refund aktif untuk pembayaran itu: tidak ada refund kedua (Task 2).
4. Pelanggan mengirim resi sesudah batas kirim balik, dua kali, dengan kurir di luar daftar, resi kosong atau spasi saja, atau untuk pesanan milik orang lain (Task 1).
5. "Tidak layak" dan "barang tidak sampai": tanpa stok dan tanpa refund; teks untuk pelanggan tidak saling tertukar (tidak sampai tidak boleh bilang "diperiksa"), dan `internal_note` tidak bocor (Task 2 dan 4).

---

### Task 1: Pelanggan mengisi resi kirim balik

**Files:**
- Modify: `app/models/return_request.rb`, `config/routes.rb` (di dalam `resource :return_request`), `app/controllers/return_requests_controller.rb`, `app/views/orders/_return_request.html.erb`
- Test: `test/models/return_request_test.rb`, `test/controllers/return_requests_controller_test.rb`

**Interfaces:**
- Consumes: `ReturnRequest#transisi` (tahap 3), `Order::COURIERS`, `ship_back_deadline` (diisi `approve`).
- Produces:
  - `ReturnRequest#ship_back(courier:, tracking_number:) -> Boolean`. Urutan pemeriksaan: (1) kurir tidak ada di `Order::COURIERS` → error `:return_courier` `"tidak valid"`; (2) resi kosong atau spasi saja → error `:return_tracking_number` `"wajib diisi"`; (3) di dalam kunci: status bukan `approved` → `"Permintaan ini sudah diproses."` di `:base`; (4) `ship_back_deadline` sudah lewat → `"Batas pengiriman barang sudah lewat."` di `:base`. Sukses: status `shipped_back`, `shipped_back_at` sekarang, `return_courier`, `return_tracking_number` (dipangkas). Pada `false`, tidak ada kolom yang berubah. Catatan: `transisi` sekarang mengembalikan `true` bila status sah; syarat tambahan di dalam kunci (batas waktu) perlu cara agar blok bisa menggagalkan transisi.
  - Route `patch :cancel` dan `patch :ship_back` di dalam `resource :return_request` (helper `ship_back_order_return_request_path(order)`).
  - `ReturnRequestsController#ship_back`: pesanan lewat `current_user.orders.find`, permintaan = `order.active_return_request`; parameter top-level `return_courier` dan `return_tracking_number`; sukses → redirect `order_path` dengan notice `"Nomor resi tersimpan. Menunggu toko memeriksa barang."`; gagal atau tidak ada permintaan → redirect dengan alert `errors.full_messages.to_sentence` (atau `"Permintaan ini tidak bisa diproses."` bila tidak ada permintaan). `require_returnable` tidak berlaku.
  - Partial `orders/_return_request`: untuk `approved`, form dengan pilihan kurir (dari `Order::COURIERS`), isian resi, tombol "Kirim resi", dan batas kirim balik; untuk `shipped_back`, teks `"Barang sedang dikirim balik. Menunggu toko memeriksa."` beserta kurir dan resi. Tombol "Batalkan permintaan" tetap hanya untuk `requested` dan `approved`.

- [ ] **Step 1: Tulis tes gagal.**
  Model (`return_request_test.rb`, permintaan `approved` lewat `buat_permintaan(status: :approved)` atau `approve`; untuk batas waktu pakai `travel_to`):
  - `"ship_back mengisi kurir, resi, dan waktu kirim"`: status `shipped_back`, `shipped_back_at` dalam 5 detik, resi dipangkas (`"  JNE123  "` menjadi `"JNE123"`).
  - `"ship_back menolak kurir di luar daftar"`; `"ship_back menolak resi kosong atau spasi saja"` (`nil`, `""`, `"   "`): `false`, error di kolom yang tepat, status tetap `approved`, kolom resi kosong.
  - `"ship_back dari status selain approved ditolak"` untuk setiap status lain: `"Permintaan ini sudah diproses."`.
  - Batas waktu: `travel_to(deadline - 1.second)` berhasil; tepat `deadline` berhasil; `travel_to(deadline + 1.second)` gagal dengan `"Batas pengiriman barang sudah lewat."` dan status tetap `approved`.
  - `"ship_back dua kali: yang kedua false dan resi tidak berubah"`; `"objek basi tidak bisa mengirim resi untuk permintaan yang sudah dibatalkan"` (dua objek dari baris yang sama; yang satu `cancel`, yang lain `ship_back` → `false`, status `canceled`).
  - `"pelanggan tidak bisa membatalkan setelah barang dikirim balik"`: `cancel` dari `shipped_back` → `false`.
  Controller (`return_requests_controller_test.rb`): `"pelanggan mengisi resi"` (redirect, notice persis, status dan kolom); `"resi kosong ditolak dengan pesan"`; `"kurir di luar daftar ditolak"`; `"resi sesudah batas waktu ditolak"` (`travel_to`); `"mengirim resi dua kali: yang kedua ditolak tanpa error"`; `"pesanan milik orang lain: 404 dan permintaan tidak berubah"`; `"tanpa login diarahkan ke halaman login"`; `"pesanan tanpa permintaan: alert, bukan error"`; `"permintaan requested belum bisa diisi resinya"` (alert, status tetap).
  Halaman pesanan (`orders_controller_test.rb`): permintaan `approved` menampilkan form (`form[action=ship_back path]`, semua kurir sebagai `option`, isian resi); `shipped_back` menampilkan `"Barang sedang dikirim balik. Menunggu toko memeriksa."`, kurir, resi, dan **tidak** menampilkan form resi maupun tombol "Batalkan permintaan"; `requested` tidak menampilkan form resi.

- [ ] **Step 2: Jalankan** ketiga berkas tes → FAIL.

- [ ] **Step 3: Implementasi** `ship_back`, route, action, dan partial. Cek `ls app/controllers app/helpers` untuk nama berkas.

- [ ] **Step 4: Jalankan** tes Step 2 → PASS; `bin/rails test` → angka sama dengan baseline.

- [ ] **Step 5: Percobaan manual** (development): setujui satu permintaan sebagai admin; sebagai pelanggan isi kurir dan resi; muat ulang: teks "Barang sedang dikirim balik", tombol batal hilang. Coba juga resi kosong.

- [ ] **Step 6: Commit** `feat: pelanggan mengisi resi pengiriman balik`.

---

### Task 2: Pemeriksaan barang di model (stok dan refund)

**Files:**
- Modify: `app/models/return_request.rb`
- Test: `test/models/return_request_test.rb`

**Interfaces:**
- Consumes: `ReturnRequest#transisi` (tahap 3), status `shipped_back` (Task 1), `Refund.request!`, `SubmitRefundJob`, `Order#order_items`.
- Produces (semua `Boolean`; pada `false`, `errors` berisi alasannya dan tidak ada kolom, stok, atau refund yang berubah):
  - `ReturnRequest#accept(admin_note:, internal_note: nil) -> Boolean`. Hanya dari `shipped_back`. Dalam satu transaksi dengan kunci pesanan: stok tiap barang bertambah sebesar `quantity` (produk dikunci berurutan menurut `product_id`, seperti `Order#cancel`); `Refund.request!(payment: <pembayaran confirmed milik pesanan>, reason: "Retur disetujui")`; `refund_id` tersimpan; status `accepted`; `received_at` dan `resolved_at` terisi; `admin_note` dan `internal_note` tersimpan. Sesudah kunci dilepas: `SubmitRefundJob.perform_later(refund.id)` hanya bila `payment.gateway?`. Pesanan tanpa pembayaran `confirmed` → `false`, error `:base` `"Pesanan ini tidak punya pembayaran yang lunas."`, tidak ada yang berubah.
  - `ReturnRequest#reject_item(admin_note:, internal_note: nil) -> Boolean`: hanya dari `shipped_back`; status `item_rejected`; `received_at` dan `resolved_at` terisi; tanpa stok dan tanpa refund.
  - `ReturnRequest#mark_not_received(admin_note:, internal_note: nil) -> Boolean`: hanya dari `shipped_back`; status `not_received`; `resolved_at` terisi, `received_at` tetap kosong; tanpa stok dan tanpa refund.
  - `admin_note` kosong atau spasi saja pada ketiganya → `false`, error `:admin_note` `"wajib diisi untuk keputusan pemeriksaan"`. Status asal salah → `"Permintaan ini sudah diproses."` di `:base`.

- [ ] **Step 1: Tulis tes gagal** di `return_request_test.rb` (permintaan `shipped_back` lewat `approve` lalu `ship_back`; pesanan dengan dua barang berbeda jumlahnya untuk menguji stok per barang; pembayaran gateway `confirmed` dari helper):
  - **accept:** `"accept menambah stok tiap barang sebesar jumlahnya"` (dua produk, jumlah 1 dan 2); `"accept membuat satu refund penuh untuk pembayaran confirmed dan menautkannya"` (`Refund.count` +1, `amount == order.total`, `reason == "Retur disetujui"`, `refund_id` sama, status `requested`); `"accept mengisi status, received_at, resolved_at, dan catatan"`; `"accept untuk pembayaran gateway menjadwalkan SubmitRefundJob"` (`assert_enqueued_with(job: SubmitRefundJob, args: [ refund.id ])`); `"accept untuk pembayaran manual tidak menjadwalkan SubmitRefundJob"` (`update_columns(channel: manual)`, `assert_no_enqueued_jobs only: SubmitRefundJob`); `"accept tidak mengubah status pesanan"` (tetap `completed`).
  - **Tepat sekali:** `"accept dua kali: stok bertambah sekali dan hanya satu refund"`; `"objek basi tidak bisa meng-accept lagi"` (dua objek dari baris yang sama; yang kedua `false`; stok dan `Refund.count` tidak berubah dari hasil yang pertama).
  - **Gagal utuh:** `"accept tanpa pembayaran confirmed ditolak dan stok tidak berubah"` (hapus atau ubah status pembayaran lewat `update_columns`; `false`, error persis, stok sama, `Refund.count` sama, status tetap `shipped_back`); `"accept saat sudah ada refund aktif tidak membuat refund kedua"` (`Refund.request!` lebih dulu: `Refund.count` tidak bertambah, `refund_id` menunjuk refund yang ada); refund `failed` yang lama tidak menghalangi refund baru.
  - **Catatan wajib:** untuk ketiga method, catatan `nil`, `""`, `"   "` ditolak, status tetap `shipped_back`, stok dan refund tidak berubah.
  - **reject_item:** status `item_rejected`; `received_at` dan `resolved_at` terisi; `Refund.count` dan stok tidak berubah.
  - **mark_not_received:** status `not_received`; `received_at` kosong; `resolved_at` terisi; `Refund.count` dan stok tidak berubah.
  - **Status asal:** untuk ketiga method, setiap status selain `shipped_back` (termasuk `approved`, `accepted`, `item_rejected`, `not_received`) ditolak dengan `"Permintaan ini sudah diproses."`, tanpa efek samping.
  - **Tidak ada transisi keluar:** dari `accepted`, `item_rejected`, dan `not_received`, `cancel`, `approve`, `reject`, `ship_back` semuanya `false`.
  - `"internal_note tersimpan pada ketiga keputusan"`.

- [ ] **Step 2: Jalankan** `bin/rails test test/models/return_request_test.rb` → FAIL.

- [ ] **Step 3: Implementasi** ketiga method. Pola: validasi `admin_note` di luar kunci (seperti `reject`), lalu `transisi(dari: %i[shipped_back])`; `accept` membungkus stok dan refund dalam transaksi yang sama dengan `update!` status sehingga gagal di tengah membatalkan semuanya; penjadwalan job di luar transaksi.

- [ ] **Step 4: Jalankan** tes Step 2 → PASS; `bin/rails test` → angka sama dengan baseline.

- [ ] **Step 5: Commit** `feat: pemeriksaan barang retur, stok bertambah dan refund otomatis`.

---

### Task 3: Laporan penjualan mengecualikan pesanan yang direfund

**Files:**
- Modify: `app/models/order.rb` (scope `laku`), `app/models/user.rb` (`dengan_statistik`)
- Test: `test/models/order_test.rb`, `test/models/user_test.rb`, `test/models/product_test.rb`, `test/controllers/admin/dashboard_controller_test.rb`, `test/controllers/admin/customers_controller_test.rb`

**Interfaces:**
- Consumes: `Refund` (status `requested`, `succeeded`, `failed`), `Order::LAKU`.
- Produces: `Order.laku` mengecualikan pesanan yang punya refund `requested` atau `succeeded`; `User.dengan_statistik` menghitung `total_belanja` dengan aturan yang sama (satu definisi dipakai keduanya, bukan dua salinan); `jumlah_pesanan` tetap menghitung semua pesanan. `Admin::DashboardController`, `Order.penjualan_per_hari`, `Product.top_of_the_month`, dan tampilan pelanggan admin otomatis ikut karena memakai kedua tempat itu.

- [ ] **Step 1: Tulis tes gagal.**
  - `order_test.rb`: `"laku memuat pesanan paid, shipped, completed tanpa refund"`; `"laku tidak memuat pesanan dengan refund requested"`; `"... succeeded"`; `"laku tetap memuat pesanan dengan refund failed"`; `"laku tidak memuat pesanan canceled"`; `"pesanan dengan dua refund (satu failed lalu satu requested) tidak dihitung"`.
  - `user_test.rb`: `"total_belanja tidak menghitung pesanan yang direfund (requested dan succeeded)"`, `"total_belanja tetap menghitung pesanan dengan refund failed"`, `"jumlah_pesanan tetap menghitung pesanan yang direfund"`, `"pelanggan tanpa pesanan tetap muncul dengan total_belanja 0"`; selisihnya harus sama dengan `Order.laku.where(user:).sum(:total)` (keduanya konsisten).
  - `product_test.rb`: `top_of_the_month` tidak menghitung penjualan dari pesanan yang direfund (produk lain yang terjual lebih sedikit tetapi tidak direfund menang).
  - `dashboard_controller_test.rb`: pendapatan dan jumlah pesanan di dasbor tidak menghitung pesanan yang direfund (ambil dari `assigns` atau dari teks rupiah di halaman).
  - `customers_controller_test.rb`: halaman daftar dan detail pelanggan menampilkan `total_belanja` tanpa pesanan yang direfund.

- [ ] **Step 2: Jalankan** kelima berkas tes → FAIL (hanya tes retur baru yang merah; tes lama tetap hijau).

- [ ] **Step 3: Implementasi** perubahan `Order.laku` (kondisi `where.not(id: <refund aktif>.select(:order_id))`) dan `User.dengan_statistik` (`FILTER (WHERE ... AND NOT EXISTS (...))`), memakai satu definisi "refund aktif" bersama.

- [ ] **Step 4: Jalankan** tes Step 2 → PASS; `bin/rails test` → angka sama dengan baseline.

- [ ] **Step 5: Commit** `feat: laporan penjualan mengecualikan pesanan yang sudah direfund`.

---

### Task 4: Antarmuka pemeriksaan admin dan status akhir untuk pelanggan

**Files:**
- Create: `test/integration/return_flow_test.rb`
- Modify: `config/routes.rb` (namespace `admin`), `app/controllers/admin/return_requests_controller.rb`, `app/views/admin/orders/show.html.erb`, `app/views/orders/_return_request.html.erb`
- Test: `test/controllers/admin/return_requests_controller_test.rb`, `test/controllers/admin/orders_controller_test.rb`, `test/controllers/orders_controller_test.rb`, `test/integration/return_flow_test.rb`

**Interfaces:**
- Consumes: `accept`, `reject_item`, `mark_not_received` (Task 2), `ship_back` (Task 1), helper badge (tahap 3).
- Produces:
  - Route di `namespace :admin` pada `resources :return_requests`, `member`: `patch :accept`, `patch :reject_item`, `patch :not_received` (helper `accept_admin_return_request_path`, `reject_item_admin_return_request_path`, `not_received_admin_return_request_path`).
  - `Admin::ReturnRequestsController#accept`, `#reject_item`, `#not_received` (parameter `admin_note`, `internal_note`; memanggil `accept`, `reject_item`, `mark_not_received`). Notice: `"Barang diterima dan layak. Refund dibuat dan stok dikembalikan."`, `"Barang diperiksa dan ditandai tidak layak."`, `"Permintaan ditutup: barang tidak sampai."`. Gagal → redirect ke `admin_order_path` dengan `alert` dari `errors.full_messages.to_sentence`.
  - Halaman admin pesanan: untuk permintaan `shipped_back`, tampil kurir, resi, `shipped_back_at`, dan form dengan `admin_note` ("Catatan untuk pelanggan, wajib"), `internal_note`, dan tiga tombol "Barang layak, refund", "Barang tidak layak", "Barang tidak sampai" (tujuan masing-masing lewat `formaction`); untuk permintaan lain, kurir dan resi tetap tampil bila ada, tanpa tombol.
  - Partial pelanggan `orders/_return_request`, teks per status (judul tebal): `accepted` `"Barang diterima. Dana dikembalikan lewat refund."` (rincian refund sudah ada di bagian "Pengembalian dana" halaman yang sama), `item_rejected` `"Barang sudah diperiksa dan dinyatakan tidak layak."`, `not_received` `"Barang tidak sampai ke toko."`; `admin_note` tampil berlabel "Catatan toko"; `internal_note` tidak pernah dirender; tidak ada tombol aksi pelanggan pada status akhir.

- [ ] **Step 1: Tulis tes gagal.**
  Controller admin (`return_requests_controller_test.rb`, permintaan `shipped_back`): `"admin menandai layak"` (redirect, notice persis, `accepted`, stok bertambah, `Refund.count` +1); `"layak untuk pembayaran gateway menjadwalkan SubmitRefundJob"`; `"admin menandai tidak layak"`; `"admin menandai barang tidak sampai"`; `"keputusan tanpa catatan ditolak (untuk ketiganya) dan tidak mengubah apa pun"` (alert memuat `"wajib diisi untuk keputusan pemeriksaan"`, stok dan refund sama); `"keputusan dua kali: yang kedua ditolak, stok bertambah sekali"`; `"keputusan pada permintaan yang belum dikirim balik ditolak"` (`requested` dan `approved`); `"pelanggan biasa tidak bisa memutuskan"` (ketiga aksi → redirect `root_path`, status dan stok tidak berubah); `"tanpa login diarahkan ke halaman login"`; `"permintaan yang tidak ada: 404"`; `"parameter status tidak berpengaruh"`.
  Halaman admin pesanan (`admin/orders_controller_test.rb`): `shipped_back` menampilkan kurir, resi, dan ketiga tombol (cek `form[action=?], [formaction=?]` dengan ketiga path); `approved`, `accepted`, `item_rejected`, `not_received` tidak menampilkan satupun dari ketiga tombol itu; kurir dan resi tetap tampil untuk `accepted`.
  Halaman pelanggan (`orders_controller_test.rb`): teks tiap status akhir persis; `accepted` menampilkan juga bagian "Pengembalian dana"; `not_received` **tidak** memuat kata `"diperiksa"` maupun `"tidak layak"` (`assert_no_match` pada `response.body`) dan `item_rejected` tidak memuat `"tidak sampai"`; `internal_note` tidak bocor pada ketiga status akhir; tidak ada tombol "Batalkan permintaan", form resi, atau tautan "Ajukan Pengembalian" pada status akhir.
  Integrasi (`test/integration/return_flow_test.rb`), satu alur lewat HTTP dari awal sampai akhir dengan dua sesi (pelanggan dan admin): pesanan `shipped` dengan pembayaran gateway `confirmed` dan stok diketahui → pelanggan "Pesanan Diterima" → mengajukan retur dengan foto → admin menyetujui → pelanggan mengisi resi → admin "Barang layak, refund" → stok bertambah sebesar jumlah pesanan, ada satu `Refund` `requested` senilai total, `SubmitRefundJob` terjadwal, pesanan tetap `completed`, pesanan tidak lagi masuk `Order.laku`, dan halaman pelanggan menampilkan teks status akhir tanpa catatan internal. Alur kedua yang lebih pendek: barang tidak sampai → stok dan `Refund.count` tidak berubah, pesanan tetap masuk `Order.laku`.

- [ ] **Step 2: Jalankan** keempat berkas tes → FAIL.

- [ ] **Step 3: Implementasi** route, tiga action, bagian admin, dan partial pelanggan. Form admin pemeriksaan: satu form dengan tiga tombol memakai `formaction`, pola yang sama dengan setujui/tolak.

- [ ] **Step 4: Jalankan** tes Step 2 → PASS; `bin/rails test` → angka sama dengan baseline.

- [ ] **Step 5: Percobaan manual** (development, `bin/dev` atau server plus `bin/jobs` bila memakai gateway tiruan): jalankan satu alur penuh sampai "Barang layak, refund"; periksa stok produk bertambah, pesanan muncul dengan refund di halaman admin, dan dasbor tidak lagi menghitung pesanan itu. Ulangi dengan "Barang tidak sampai".

- [ ] **Step 6: Commit** `feat: admin memeriksa barang retur dan pelanggan melihat hasil akhir`.

---

## Self-review

- **Cakupan spec:** tahap 4 (resi) di Task 1; 5.4 (layak: stok tepat sekali plus refund, tidak layak, tidak sampai) di Task 2; 5.6 dan invarian 6 (laporan, `Order.laku`, `User#total_belanja`) di Task 3; 5.7 (antarmuka admin dan pelanggan untuk pemeriksaan, catatan internal tidak bocor) dan alur ujung ke ujung di Task 4. Invarian 1 (refund hanya dari `accepted`), 2 (stok sekali), 4 (transisi sah, tanpa transisi keluar), 7 (status pesanan tetap) diuji di Task 2 dan 4.
- **Belum dikerjakan (tahap 6):** `ExpireReturnRequestsJob` untuk `approved` yang lewat `ship_back_deadline`, dan daftar admin dengan filter. Sampai itu selesai, permintaan `approved` yang tidak pernah dikirim balik tetap menggantung (tidak merusak apa pun; resi sesudah batas ditolak oleh `ship_back`).
- **Keputusan pengusul yang perlu dikonfirmasi:** catatan wajib untuk ketiga keputusan; `received_at` kosong pada `not_received`; `jumlah_pesanan` pelanggan tetap menghitung semua pesanan; refund aktif yang sudah ada dipakai ulang (tanpa refund kedua) saat "Layak"; kurir kirim balik memakai daftar `Order::COURIERS`.
- **Konsistensi nama:** `ship_back`, `accept`, `reject_item`, `mark_not_received` (model); `ship_back_order_return_request_path`, `accept_admin_return_request_path`, `reject_item_admin_return_request_path`, `not_received_admin_return_request_path` (route) dipakai sama di semua task. Aksi controller admin `not_received` memanggil method model `mark_not_received` (nama berbeda disengaja agar tidak bentrok dengan predikat enum `not_received?`).
- **Urutan:** Task 2 memakai status `shipped_back` dari Task 1; Task 4 memakai Task 1 dan 2; Task 3 berdiri sendiri dan boleh dikerjakan sebelum atau sesudah Task 2.
