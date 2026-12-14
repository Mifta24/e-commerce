# Pesanan Sampai, Pesanan Selesai yang Final, dan Retur Sebelum Selesai — Desain

Tanggal: 2026-12-11. Status: selesai 2026-12-14 (rencana: plans/2026-12-11-pesanan-sampai.md, Task 1–7).
Mengubah sebagian [Desain Retur & Refund](2026-12-01-retur-refund-design.md) (bagian 5.1 dan 5.3) dan keputusan "verified = completed" di [Desain Rating](2026-11-26-product-ratings-design.md).

## 1. Tujuan dan alasan

Sekarang "Pesanan Diterima" (`completed`) hanya berarti barang sampai: pembeli masih bisa mengajukan retur sampai 7 hari sesudahnya. Pemilik ingin aturan seperti marketplace pada umumnya: **pesanan `completed` itu final**. Pembeli mengecek barang setelah sampai, lalu memilih menyelesaikan pesanan atau mengajukan retur. Setelah selesai (ditekan pembeli atau otomatis), tidak bisa retur lagi. Ini juga membuat rating bersih: hanya pesanan `completed` yang boleh menilai, dan pesanan yang diretur tidak pernah `completed`.

Toko belum tahu kapan paket sampai. Pemilik memilih admin yang menandainya.

## 2. Alur baru

```
paid ──admin kirim──▶ shipped ──admin "Tandai Sudah Sampai"──▶ delivered ──pembeli "Pesanan Selesai" / otomatis──▶ completed (FINAL)
                         │                                         │
                         │ pembeli "Pesanan Selesai" / otomatis     └──pembeli ajukan retur──▶ (proses retur) ──diterima──▶ returned
                         └──────────────────────────────────────────────────────────────────▶ completed (FINAL)
```

- **Status baru `delivered`** (keputusan pemilik). Penomoran enum (keputusan pemilik 2026-12-14, menggantikan usulan awal `delivered: 6`): `pending 0, paid 1, shipped 2, delivered 3, completed 4, canceled 5, returned 6`, supaya urutannya mengikuti alur. Ini hanya aman karena datanya masih dummy dan database dibangun ulang (`db:reset`); pada data nyata, menggeser nomor enum mengubah arti baris lama. Kolom baru `orders.delivered_at`.
- **Selesai otomatis** (job yang sudah ada, `AutoCompleteShippedOrdersJob`):
  - `delivered`: 3 hari setelah `delivered_at` (keputusan pemilik).
  - `shipped` yang belum ditandai sampai: 5 hari setelah `shipped_at` (keputusan pemilik; batas cadangan bila admin lupa menandai).
  - Pesanan yang punya permintaan retur aktif (tidak `canceled`, dan belum selesai diproses) **tidak** diselesaikan otomatis.
- **Retur hanya dari `delivered`** (keputusan pemilik). Pesanan `shipped` dan `completed` tidak bisa diretur.
- **"Pesanan Selesai"** oleh pembeli: dari `shipped` atau `delivered`, menjadi `completed`. Final.
- **Rating:** hanya pesanan `completed` (sudah begitu sejak keputusan pemilik 2026-12-11). Pesanan yang returnya berakhir tanpa refund lalu menjadi `completed` **boleh** memberi rating (keputusan pemilik, lihat 6.7).

## 3. Tujuan

1. Admin bisa menandai pesanan `shipped` menjadi `delivered` dari halaman pesanan admin.
2. Pembeli bisa mengajukan retur hanya saat `delivered`, dan menyelesaikan pesanan saat `shipped` atau `delivered`.
3. Pesanan `completed` tidak bisa diretur lagi.
4. Job menyelesaikan pesanan menurut batas baru dan melewati pesanan yang sedang diretur.
5. Semua tempat yang menghitung atau menampilkan status ikut mengenal `delivered`.

## 4. Bukan tujuan

- Pelacakan resi otomatis dari layanan kurir.
- Pembeli menandai sendiri "barang sudah sampai" (pembeli cukup menekan "Pesanan Selesai").
- Retur sebagian barang (tetap seluruh pesanan, seperti spec retur).
- Mengubah alur internal retur (`requested → approved → shipped_back → accepted/item_rejected/...`), refund, dan pembatalan.
- Memindahkan data lama (lihat bagian 7).

## 5. Anti-tujuan (gagal walau jalan)

- Pesanan `completed` masih bisa diajukan retur (lewat tombol atau request manual).
- Pesanan selesai otomatis saat ada permintaan retur yang masih berjalan.
- Pesanan `delivered` hilang dari laporan penjualan, produk terlaris, total belanja pelanggan, atau badge/filter admin, karena hanya `shipped` yang dikenali.
- Halaman pesanan pembeli/admin error karena label/badge tidak mengenal `delivered`.
- Pembeli bisa menandai pesanannya sendiri `delivered`, atau admin bisa menandai pesanan selain `shipped`.
- Rating terbuka untuk pesanan `delivered`.

## 6. Desain

### 6.1 Data
- `orders.delivered_at` (datetime, boleh kosong).
- `enum :status` mendapat `delivered: 3`; `completed`, `canceled`, `returned` bergeser menjadi 4, 5, 6 (lihat bagian 2).
- Konfigurasi di `config/initializers/returns.rb` (`Rails.configuration.x.returns`):
  - `delivered_complete_days` dari `DELIVERED_COMPLETE_DAYS`, default `3`.
  - `auto_complete_days` (sudah ada) default berubah dari `7` menjadi `5`; artinya kini "batas cadangan sejak dikirim bila belum ditandai sampai".
  - `window_days` (`RETURN_WINDOW_DAYS`) tidak dipakai lagi; dihapus beserta pemakaiannya.

### 6.2 Model `Order`
- `Order#deliver` (admin): `shipped` → `delivered` di dalam `with_lock`, mengisi `delivered_at`; `false` bila bukan `shipped`. Mengirim notifikasi `order_delivered` ke pembeli (lihat 6.6).
- `Order#receive` (pembeli, "Pesanan Selesai") dan `Order#complete` (admin, job): dari `shipped` **atau** `delivered` → `completed` + `completed_at`. Method privat `finish_shipped` diubah menerima kedua status (nama boleh diganti).
- **Retur yang sedang berjalan**: satu konsep dipakai di 6.2, 6.3, 6.5 dan 6.7: `ReturnRequest::IN_PROGRESS_STATUSES = %w[requested approved shipped_back]`, scope `ReturnRequest.in_progress`, dan `Order#return_in_progress?`. (`Order#active_return_request`, yaitu permintaan apa pun yang tidak `canceled`, tetap dipakai `return_blocker` supaya satu pesanan hanya punya satu retur selain yang dibatalkan.)
- **Tidak bisa diselesaikan selama ada retur aktif** (`requested`, `approved`, `shipped_back`), oleh pembeli, admin, maupun job (pilihan saya, mengikuti "completed itu final"). Pemeriksaan ada **di dalam kunci** `with_lock`, sehingga juga menutup celah job: pesanan lolos scope, lalu pembeli mengajukan retur sebelum `complete` berjalan. Tombol "Pesanan Selesai" (pembeli) dan "Selesaikan" (admin) disembunyikan saat retur aktif. Pembeli yang berubah pikiran membatalkan permintaannya dulu.
- `Order#return_blocker`: syarat pertama menjadi "status `delivered`" (pesan: `"Pengembalian hanya bisa diajukan setelah pesanan sampai."`). Syarat jendela 7 hari dihapus. Syarat lain tetap (pembayaran lunas, belum ada refund aktif, belum ada permintaan aktif).
- Scope `auto_completable` diganti: (`shipped` dengan `shipped_at` < `auto_complete_days` lalu) **atau** (`delivered` dengan `delivered_at` < `delivered_complete_days` lalu), **dikurangi** pesanan yang punya `ReturnRequest.in_progress`.
- `SOLD_STATUSES` menjadi `%w[paid shipped delivered completed]`. Semua yang memakai `Order.sold` ikut benar (dashboard, produk terlaris, `User#total_spent`). Komentar dan kode lama yang menyebut `paid shipped completed` secara tertulis (misalnya di `Product`) diperiksa.

### 6.3 Retur (`ReturnRequest`)
- Saat retur **diterima** (`accepted`): pesanan `delivered` → `returned` (sekarang dari `completed`). `accept` memeriksa status pesanan: hanya `delivered`, kecuali permintaan lama untuk pesanan `completed` (bagian 7). Pesanan dengan status lain → `accept` gagal tanpa refund.
- Saat retur **berakhir tanpa refund** (`rejected`, `item_rejected`, `not_received`, `expired`, `canceled`): pesanan tetap `delivered`. Job berikutnya menyelesaikannya bila batasnya sudah lewat (batas tidak diulang dari awal). Pilihan saya: memberi waktu tambahan membuka celah "ajukan lalu batalkan untuk menunda".
- Pembeli yang permintaannya `canceled` boleh mengajukan lagi selama pesanan masih `delivered` (perilaku sekarang dipertahankan).

### 6.4 Admin
- Halaman pesanan admin: tombol **"Tandai Sudah Sampai"** untuk pesanan `shipped` (rute `PATCH /admin/orders/:id/deliver`, pola sama dengan tombol kirim/selesaikan yang ada). Menampilkan `delivered_at` dan batas selesai otomatis.
- Filter daftar pesanan admin dan dashboard mengenal `delivered` ("Sudah sampai").

### 6.5 Pembeli
- Label status `delivered`: **"Sudah Sampai"** (warna `info`/`primary`, builder memilih yang berbeda dari "Dikirim").
- Tombol "Pesanan Diterima" diganti **"Pesanan Selesai"**, tampil untuk `shipped` dan `delivered`, dengan konfirmasi `"Setelah pesanan selesai, pengembalian tidak bisa diajukan lagi. Lanjutkan?"`.
- Pesanan `shipped`/`delivered` menampilkan "Selesai otomatis pada <tanggal>" (dari batas di 6.2). Pesanan dengan retur aktif menampilkan bahwa penyelesaian otomatis ditunda.
- "Ajukan Pengembalian" hanya untuk `delivered` (mengikuti `return_blocker`).

### 6.6 Notifikasi
- Jenis baru `order_delivered` (pilihan saya): notifikasi in-app + web push untuk pembeli, teks `"Pesanan <invoice> sudah sampai. Selesaikan pesanan atau ajukan pengembalian sebelum <tanggal>."`. Masuk ke `Notification::KINDS` dan `NotificationPreference::KINDS` (label "Pesanan sampai"), mengikuti pola `order_shipped`. Tanpa email (pilihan saya; email tidak menambah informasi penting).

### 6.7 Rating
- `User#purchased?` tidak berubah: hanya pesanan `completed` yang membuka rating. Pesanan `delivered` tidak membuka rating.
- **Retur yang berakhir tanpa refund tidak menutup rating** (keputusan pemilik): pembeli menyimpan barangnya dan tidak mendapat uang kembali, jadi ia pembeli sah; ulasannya ("barang cacat tapi retur ditolak") justru berguna bagi pembeli lain.
- Halaman pesanan ([orders/show.html.erb](../../../app/views/orders/show.html.erb)): syarat form rating diubah dari `@order.active_return_request.nil?` menjadi `!@order.return_in_progress?`. Dengan alur baru, pesanan `completed` tidak pernah punya retur yang sedang berjalan; syarat ini hanya tersisa untuk permintaan lama (bagian 7). Tampilan dan server kini cocok: server sudah menerima rating dari pembeli ini, tampilan sekarang ikut menampilkannya.

## 7. Data lama dan masa peralihan (pilihan saya)
- Tidak ada pesanan `delivered` sebelum fitur ini; tidak ada migrasi data.
- Pesanan `completed` lama yang masih dalam 7 hari: setelah fitur ini **tidak bisa** retur lagi (`completed` kini final). Diterima: toko masih tahap pengembangan.
- Permintaan retur yang sedang berjalan untuk pesanan `completed`: dibiarkan selesai dengan alur retur yang ada; bila diterima, pesanan menjadi `returned` seperti sekarang (perpindahan `completed → returned` tetap diizinkan khusus untuk permintaan yang sudah ada). Builder boleh memilih cara paling sederhana yang memenuhi ini.

## 8. Pengujian (Claude menulis tes, pemilik menulis kode)
- Model `Order`: `deliver` hanya dari `shipped`; `receive`/`complete` dari `shipped` dan `delivered`, tidak dari status lain; `return_blocker` menolak `shipped` dan `completed`, menerima `delivered`; `auto_completable` sesuai 3/5 hari dan melewati retur aktif; `sold` memuat `delivered`.
- Job: menyelesaikan yang lewat batas, melewati yang diretur, menyelesaikan setelah retur ditolak bila batas sudah lewat.
- `ReturnRequest`: `accepted` mengubah `delivered` → `returned`; berakhir tanpa refund → tetap `delivered`; `in_progress` hanya memuat `requested`, `approved`, `shipped_back`; `Order#return_in_progress?` benar/salah sesuai itu.
- Controller/tampilan: admin menandai sampai (customer ditolak); tombol "Pesanan Selesai" dan "Ajukan Pengembalian" muncul sesuai status; request manual retur untuk `completed`/`shipped` ditolak; label/badge `delivered` tidak error; rating tidak terbuka untuk `delivered`; form rating tampil untuk pesanan `completed` yang returnya `rejected`/`item_rejected`; notifikasi `order_delivered` terkirim.
- Tes retur dan "Pesanan Diterima" lama yang mengandalkan aturan "retur setelah completed" disesuaikan.

## 9. Risiko yang diterima (keputusan pemilik)
- Batas cadangan 5 hari sejak dikirim: bila admin tidak menandai sampai dan paket tiba di hari ke-5 atau lebih, pesanan selesai saat/ sebelum tiba dan pembeli tidak sempat retur.
- Retur hanya dari `delivered`: pembeli bergantung pada admin menandai sampai tepat waktu.
- Kedua angka bisa diubah lewat ENV tanpa mengubah kode.

## 10. Diserahkan ke pembuat
Warna badge `delivered`, letak tombol admin, teks keterangan "selesai otomatis", nama method privat, urutan pengerjaan.
