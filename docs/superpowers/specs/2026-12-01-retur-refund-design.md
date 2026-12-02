# Desain: Pesanan Diterima, Retur Barang, dan Refund Setelah Retur

Tanggal: 2026-12-01
Status: draf, menunggu persetujuan (builder check selesai; tiga keputusan pengusul ditandai di bagian 5.2, 5.6, 5.7)

## 1. Tujuan dan alasan

Pelanggan yang sudah menerima barang harus bisa (a) menyatakan "pesanan diterima" sendiri dan (b) mengajukan
pengembalian bila barang bermasalah, seperti di marketplace. Pengembalian berjalan dalam urutan yang melindungi
toko: **barang kembali dan diperiksa dulu, baru uang dikembalikan**.

Hari ini hanya admin yang bisa mengubah pesanan `shipped` menjadi `completed`, dan pelanggan tidak punya jalan
mengembalikan barang atau meminta uang kembali setelah pesanan lunas dan dikirim. Mesin refund (tahap 5 pembayaran
gateway) sudah ada: pembatalan pesanan lunas dan pembayaran terlambat sudah membuat `Refund`, dikirim ke gateway
lewat `SubmitRefundJob`, dan diselesaikan lewat callback atau ditandai manual oleh admin. Fitur ini **memakai ulang**
mesin itu, tidak menulis ulang.

Proyek ini juga sarana belajar bagi pemiliknya; kode aplikasi ditulis oleh pemilik, penulis desain menulis tes dan
menjelaskan konsep.

## 2. Goals, non-goals, anti-goals

**Goals**
- Pelanggan menekan "Pesanan Diterima" untuk pesanan `shipped`; pesanan yang tidak ditekan selesai otomatis.
- Dalam batas waktu, pelanggan mengajukan retur lengkap dengan alasan dan foto bukti.
- Admin menyetujui atau menolak permintaan; pelanggan yang disetujui mengirim barang balik dan mengisi resi.
- Admin memeriksa barang yang tiba: layak berarti refund penuh dan stok bertambah kembali; tidak layak atau tidak sampai berarti ditutup tanpa refund.
- Permintaan yang tidak ditindaklanjuti pelanggan kedaluwarsa sendiri.
- Pelanggan dan admin selalu melihat tahap retur saat ini dan langkah berikutnya.

**Non-goals**
- Retur sebagian (per barang) dan refund sebagian: retur berlaku untuk seluruh pesanan.
- Penukaran barang, voucher pengganti, dan sengketa/banding atas keputusan "tidak layak".
- Perhitungan ongkos kirim balik: ditanggung toko, hanya dicatat sebagai resi.
- Integrasi pelacakan kurir otomatis.
- Mengubah enum status `Order`.

**Anti-goals** (gagal walau "jalan")
- Uang dikembalikan sebelum admin memastikan barang kembali dan layak.
- Stok bertambah dua kali, atau bertambah untuk barang yang tidak layak.
- Pesanan yang sudah direfund tetap terhitung sebagai penjualan di laporan.
- Pelanggan mengakses atau mengubah retur milik orang lain, atau admin-only action dipanggil pelanggan.
- Merusak alur yang sudah bekerja: ulasan produk (butuh `completed`), pembatalan, refund tahap 5, dan laporan.

## 3. Batasan

- Rails 8.1, PostgreSQL, Solid Queue, Minitest, Active Storage (sudah dipakai untuk bukti transfer). Teks UI dan komentar berbahasa Indonesia; jumlah uang integer rupiah.
- Enum `Order.status` (`pending, paid, shipped, completed, canceled`) tidak berubah. Ulasan memakai `orders.completed`; laporan memakai `Order.laku`.
- `Refund.request!(payment:, reason:)` mensyaratkan pembayaran `confirmed` dan mengembalikan refund aktif yang sudah ada (idempoten). `SubmitRefundJob` hanya dijadwalkan untuk pembayaran `gateway?`; refund manual diselesaikan admin lewat `Admin::RefundsController#complete`.
- `config/recurring.yml` hanya berlaku di production; job terjadwal tidak otomatis jalan di development.
- Konfigurasi memakai `Rails.configuration.x` dari ENV, mengikuti `config/initializers/payment.rb`.

## 4. Pendekatan yang dipertimbangkan

- **A. Model `ReturnRequest` terpisah dengan alur status sendiri (DIPILIH).** Status `Order` tidak disentuh; uang tetap lewat `Refund` yang ada.
- B. Menambah status ke `Order` (`return_requested`, `returning`, `returned`). Ditolak: membebani `Order` dan memaksa memeriksa ulang semua filter, badge, `LAKU`, dan dashboard.
- C. Memperluas `Refund` dengan status logistik. Ditolak: `Refund` adalah catatan uang; mencampur pelacakan barang membuatnya membawa kolom yang tidak relevan untuk pembatalan dan bayar terlambat.

Keputusan pengusul (boleh dikoreksi): retur untuk seluruh pesanan; batas ajukan 7 hari sejak diterima; batas kirim balik
7 hari sejak disetujui; selesai otomatis 7 hari sejak `shipped_at`; satu permintaan aktif per pesanan.

## 5. Desain

### 5.1 Pesanan Diterima

- `orders.completed_at` (datetime, baru). Diisi saat pesanan menjadi `completed` lewat jalur mana pun. Pesanan `completed` yang sudah ada diisi `updated_at` pada migrasi.
- `Order#receive` (pelanggan): `shipped` menjadi `completed` di dalam `with_lock`, mengisi `completed_at`; `false` bila bukan `shipped`. `Order#complete` (admin, sudah ada) ikut mengisi `completed_at`.
- `AutoCompleteShippedOrdersJob`: pesanan `shipped` dengan `shipped_at` lebih tua dari `auto_complete_days` (default 7) diselesaikan lewat `Order#complete`, masing-masing di dalam kunci; kegagalan satu pesanan tidak menghentikan yang lain. Terdaftar di `recurring.yml` (production) setiap jam.
- Tombol "Pesanan Diterima" di halaman pesanan pelanggan untuk pesanan `shipped`. Pelanggan hanya bisa menyelesaikan pesanannya sendiri.

### 5.2 Model `ReturnRequest`

Kolom: `order_id`, `user_id`, `status`, `reason` (salah satu dari daftar), `description` (text), `photos` (Active Storage, banyak),
`admin_note` (terlihat pelanggan: alasan tolak/hasil pemeriksaan), `internal_note` (opsional, hanya admin), `return_courier`, `return_tracking_number`, `approved_at`, `ship_back_deadline`, `shipped_back_at`,
`received_at`, `resolved_at`, `refund_id` (opsional), timestamps.

Status dan transisi sah:

```
requested --admin setuju--> approved --pelanggan isi resi--> shipped_back --admin: layak--> accepted
   |  \                        |  \                              |--admin: tidak layak--> item_rejected
   |   \--admin tolak--> rejected   \--lewat ship_back_deadline--> expired
   \--pelanggan batal (juga dari approved)--> canceled        \--admin: barang tidak sampai--> not_received
```

- `not_received` (keputusan pengusul): admin menutup permintaan yang barangnya tidak pernah tiba (resi palsu, paket hilang). Tanpa refund dan tanpa stok; catatan wajib dan tampil ke pelanggan. Dibedakan dari `item_rejected` supaya pelanggan tidak diberi tahu barangnya "diperiksa dan tidak layak" padahal tidak pernah tiba.
- Permintaan `requested` tidak punya batas waktu otomatis; admin yang menindaklanjuti (disengaja untuk tahap ini).

- Indeks unik parsial: satu permintaan per pesanan untuk semua status kecuali `canceled`.
- Alasan retur (daftar tetap): barang rusak, tidak sesuai deskripsi, salah kirim, jumlah kurang, lainnya.
- Foto: JPG/PNG/WebP, maksimal 5 MB per foto dan 3 foto (aturan serupa bukti transfer).
- Setiap transisi dilakukan di dalam `with_lock` pada permintaan, dan hanya dari status asal yang sah.

### 5.3 Syarat mengajukan

Pesanan milik pelanggan, `completed`, `completed_at` dalam `return_window_days` (default 7), punya pembayaran `confirmed`,
belum punya `Refund` aktif/berhasil, dan belum punya `ReturnRequest` selain yang `canceled`.

### 5.4 Pemeriksaan barang dan refund

Admin pada status `shipped_back` memilih satu keputusan, catatan wajib:
- **Layak** (`accepted`): dalam satu transaksi dengan kunci pesanan: stok tiap barang bertambah sebesar jumlahnya (tepat sekali), `Refund.request!` untuk pembayaran `confirmed` dengan alasan "Retur disetujui", `refund_id` tersimpan, `resolved_at` terisi. Setelah transaksi selesai, `SubmitRefundJob` dijadwalkan bila pembayaran `gateway?`; refund transfer manual diselesaikan admin seperti biasa.
- **Tidak layak** (`item_rejected`) dan **barang tidak sampai** (`not_received`): tanpa refund dan tanpa stok; catatan untuk pelanggan wajib dan tampil ke pelanggan.

### 5.5 Kedaluwarsa

`ExpireReturnRequestsJob`: permintaan `approved` dengan `ship_back_deadline` terlewat menjadi `expired`. Terdaftar di `recurring.yml` (production) setiap jam. Di development dijalankan manual.

### 5.6 Laporan

Pesanan yang punya refund **aktif** (`requested` atau `succeeded`) tidak dihitung sebagai penjualan: uangnya sudah atau sedang keluar. Refund `failed` tidak mengecualikan pesanan sampai diulang atau diselesaikan admin (uangnya masih belum keluar). Aturan ini berlaku di **semua** tempat yang menghitung penjualan: scope `Order.laku` (dashboard admin, produk terlaris bulan ini) dan `User#total_belanja`, yang saat ini memakai SQL mentah atas `Order::LAKU` dan harus diubah memakai scope yang sama supaya keduanya tidak berbeda. Pesanan `canceled` sudah otomatis tidak terhitung.

### 5.7 Antarmuka

- Pelanggan (halaman pesanan): "Pesanan Diterima" (`shipped`); "Ajukan Pengembalian" (memenuhi 5.3) dengan formulir alasan, deskripsi, foto; bagian "Pengembalian barang" yang menunjukkan status dan satu langkah berikutnya (isi resi sebelum batas, atau menunggu admin); "Batalkan permintaan" saat `requested` dan `approved`.
- Admin: daftar permintaan retur dengan filter status; di halaman pesanan, bagian "Retur" dengan tombol setuju/tolak (alasan wajib untuk tolak), dan pada `shipped_back` tombol layak/tidak layak dengan catatan.
- Formulir admin punya dua isian: **catatan untuk pelanggan** (`admin_note`, wajib saat menolak atau memutuskan hasil pemeriksaan) dan **catatan internal** (`internal_note`, opsional). Pelanggan tidak pernah melihat `internal_note`.

### 5.8 Konfigurasi

`RETURN_WINDOW_DAYS` (7), `RETURN_SHIP_BACK_DAYS` (7), `AUTO_COMPLETE_DAYS` (7), lewat `Rails.configuration.x.returns`.

## 6. Invarian yang harus selalu benar (dijadikan tes)

1. Refund hanya dibuat saat permintaan menjadi `accepted`; tidak pernah dari status lain.
2. Stok bertambah paling banyak sekali per permintaan, dan hanya saat `accepted`.
3. Tidak ada dua permintaan non-`canceled` untuk satu pesanan.
4. Transisi status hanya dari status asal yang sah; aksi ganda tidak mengulang efek. `not_received`, `item_rejected`, `rejected`, `expired`, `accepted`, dan `canceled` tidak punya transisi keluar.
5. Pelanggan tidak bisa mengajukan, membatalkan, atau mengisi resi untuk pesanan milik orang lain; aksi admin ditolak untuk pelanggan.
6. Pesanan yang punya refund `requested` atau `succeeded` tidak masuk `Order.laku` dan tidak masuk `User#total_belanja`; refund `failed` tidak mengecualikan.
7. Pesanan yang sudah `completed` tetap `completed` selama dan sesudah retur.

## 7. Pengujian

Minitest per tahap, tes lebih dulu. Cakupan wajib: `not_received` dan catatan internal tidak bocor ke pelanggan, `User#total_belanja` ikut mengecualikan pesanan yang direfund, setiap transisi sah dan tidak sah, batas waktu (di dalam dan tepat di luar), syarat pengajuan, foto (tipe, ukuran, jumlah), keamanan kepemilikan, penyelesaian otomatis dan kedaluwarsa (termasuk satu kegagalan tidak menghentikan lainnya), stok tepat sekali, refund otomatis untuk gateway dan manual, laporan penjualan.

## 8. Tahap pengerjaan

1. "Pesanan Diterima": `completed_at`, `Order#receive`, tombol pelanggan, penyelesaian otomatis, konfigurasi.
2. Pelanggan mengajukan retur: model, validasi, syarat 5.3, formulir dan tampilan pelanggan.
3. Admin menyetujui atau menolak; pelanggan membatalkan.
4. Pelanggan mengisi resi pengiriman balik.
5. Admin memeriksa barang: layak (stok dan refund) atau tidak layak; `Order.laku` mengecualikan yang direfund.
6. Kedaluwarsa otomatis dan daftar admin.

Tahap 1 sampai 3 menghasilkan alur yang bisa dicoba tanpa uang bergerak; tahap 5 menyambung ke refund.

## 9. Diserahkan ke pembangun

Nama kolom dan route persisnya, tata letak tampilan, teks pesan, struktur direktori, dan cara menyimpan daftar alasan,
selama invarian bagian 6 terjaga.
