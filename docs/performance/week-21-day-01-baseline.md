# Week 21, Day 01: Performance Baseline

Dokumen ini mencatat kondisi awal performa sebelum optimasi apa pun, supaya setiap perubahan di Day 2–5 bisa dibuktikan dengan angka.

## 1. Cara mengulang pengukuran

```bash
# sekali saja: siapkan database khusus ukur (nama harus berakhiran _perf)
export DB_NAME=e_commerce_perf
bin/rails db:prepare
bin/rails perf:seed                 # 5.025 produk, 8.000 order, dst.; hasilnya selalu sama

# ukur (hasil disimpan di tmp/perf/<LABEL>-<waktu>.json)
LABEL=baseline bin/rails perf:measure

# setelah mengubah sesuatu, ukur lagi lalu bandingkan
LABEL=after-xxx bin/rails perf:measure
BEFORE=baseline AFTER=after-xxx bin/rails perf:compare
```

Database besar (10×) untuk melihat efek skala: `SCALE=10 bin/rails perf:seed` pada database `e_commerce_big_perf`.

## 2. Kondisi pengukuran (supaya hasilnya adil)

| Hal | Pengaturan | Alasan |
|---|---|---|
| Data | seed deterministik (`Random` dengan seed tetap) | data yang sama setiap kali |
| Database | khusus `*_perf`; task menolak jalan di database lain | data kerja tidak tercemar |
| Request | melewati seluruh stack Rails lewat integration session | tanpa noise jaringan/browser |
| Cache | `MemoryStore` dalam proses, bukan Redis | awal yang selalu kosong; Redis (dipakai Sidekiq) tidak disentuh |
| Pemanasan | 1 request pemanasan, lalu 15 request terukur | request pertama memuat kode dan mengompilasi template |
| Statistik | median, bukan rata-rata | satu outlier tidak menentukan hasil |
| GC | `GC.start` sebelum tiap request, di luar jam pengukuran | menekan lonjakan akibat garbage collector |
| Logging | SQL log dan `verbose_query_logs` dimatikan | bukan bagian dari yang diukur |
| Noise | selisih di bawah **15 ms** dianggap noise | dua run berurutan dengan kode identik berbeda sampai 13,6 ms pada satu journey (home: 40,1 vs 26,5 ms) |

Ketergantungan yang harus diingat: mode **development**, `perform_caching = true`, tanpa jaringan.

## 3. Volume data dan alasannya

| Tabel | Database kecil (`e_commerce_perf`) | Database besar (`e_commerce_big_perf`) |
|---|---|---|
| Produk | 5.025 | 50.025 |
| Pelanggan | 1.002 | 10.002 |
| Order / item | 8.000 / ±20.000 | 80.000 / ±200.000 |
| Pembayaran | ±7.200 | ±72.000 |
| Rating | 4.488 | ±44.600 |
| Komentar (+balasan) | 10.000 | 100.000 |
| Favorit | 10.000 | 100.000 |
| Percakapan / pesan | 300 / ±6.800 | 3.000 / ±68.000 |
| Audit log | ±27.000 | ±270.000 |

Alasan: 5.000 produk mewakili katalog toko kecil-menengah dan cukup besar untuk memunculkan N+1 dan query berulang. Waktu server di data sekecil ini masih tipis, jadi database 10× disiapkan untuk melihat efek `Seq Scan` yang tumbuh bersama data. Popularitas produk dibuat miring (sedikit produk laris, banyak produk sepi) supaya "produk terlaris" dan counter bermakna.

Tidak ada model **tags** di proyek ini; pengelompokan produk diwakili **kategori** (keputusan: tags tidak ditambahkan).

## 4. User journey yang diukur

| Journey | Pengguna | Halaman |
|---|---|---|
| home | tamu | `/` |
| catalog | tamu | `/products` |
| catalog_search | tamu | `/products?q=Premium` |
| catalog_top_rated | tamu | `/products?sort=rating&min_rating=4` |
| catalog_category | tamu | `/products?category=<kategori terbesar>` |
| product_detail | tamu | produk dengan ulasan terbanyak |
| admin_dashboard | admin | `/admin` |
| admin_orders | admin | `/admin/orders` |
| admin_orders_status | admin | `/admin/orders?status=completed` |
| admin_audit_logs | admin | `/admin/audit_logs` |

Belum tercakup: halaman pembeli yang sudah login (keranjang, daftar order, chat, notifikasi), checkout, dan unggah gambar.

## 5. Budget

Query adalah budget yang ketat. Waktu hanya bermakna di database besar. Alasan lengkap tiap angka ada di `BUDGETS` pada [lib/tasks/perf_measure.rake](../../lib/tasks/perf_measure.rake).

| Journey | Budget waktu | Budget query | Alasan singkat |
|---|---|---|---|
| home | 100 ms | 12 | ±12 query cukup untuk produk unggulan, favorit, kategori, dan gambar |
| catalog, search, top_rated, category | 100 ms | 7 | kategori + hitung + halaman + gambar ≈ 6 |
| product_detail | 100 ms | 13 | batas atas tetap: produk, 2 hitungan komentar, komentar+balasan+penulisnya, ulasan+penulis+foto, gambar, kategori (dicek: 0 komentar = 6 query, 135 komentar + 68 ulasan = 13, tidak tumbuh seiring data) |
| admin_dashboard | 200 ms | 18 | banyak COUNT terpisah yang bisa digabung |
| admin_orders, orders_status, audit_logs | 200 ms | 12 | halaman ±5 query + layout admin yang dipangkas |

Layout admin menjalankan 9 query di **setiap** halaman (2 autentikasi + 7 badge/navigasi: pembayaran/retur/pesan/laporan/notifikasi, favorit, keranjang). Itu sebabnya halaman admin yang sederhana pun tidak bisa di bawah ±9 query tanpa mengubah layout.

## 6. Hasil baseline

Median dari 15 request, database `e_commerce_perf`, sebelum index apa pun.

| Journey | Median (ms) | Query | Pola berulang | DB (ms) | View (ms) | Status budget |
|---|---|---|---|---|---|---|
| home | 27,9 | **20** | **9×** `active_storage_attachments` | 10,5 | 11,6 | di atas budget (query) |
| catalog | 14,8 | 6 | – | 3,3 | 7,4 | ok |
| catalog_search | 35,4 | 6 | – | 20,4 | 9,0 | ok |
| catalog_top_rated | 22,4 | 6 | – | 6,4 | 10,1 | ok |
| catalog_category | 16,2 | 6 | – | 2,8 | 8,9 | ok |
| product_detail | 27,3 | **13** | 3× `users WHERE id IN` (3 batch `includes` yang sah, bukan N+1) | 6,5 | 15,7 | di atas budget (query) |
| admin_dashboard | 52,0 | **22** | – | 24,6 | 14,0 | di atas budget (query) |
| admin_orders | 24,7 | **14** | – | 7,9 | 11,7 | di atas budget (query) |
| admin_orders_status | 24,1 | **14** | – | 7,4 | 11,6 | di atas budget (query) |
| admin_audit_logs | 25,0 | **13** | – | 8,5 | 10,7 | di atas budget (query) |

Bacaan: tidak ada journey yang melewati budget **waktu** di data sekecil ini. Yang melewati budget adalah **jumlah query** (6 dari 10).

Temuan tambahan dari daftar SQL tiap halaman:
- Beranda dan katalog menjalankan `SELECT categories WHERE id IS NULL` yang selalu kosong. Itu `find_by(id: params[:category])` yang tetap dieksekusi walau parameter tidak ada.
- Query paling lambat per halaman: pencarian `ILIKE` (10 ms di database kecil) dan agregasi produk terlaris di dashboard (7 ms).

## 7. Tiga jalur yang diusulkan untuk dikerjakan (USULAN, ubah sesuai pertimbanganmu)

1. **Beranda: N+1 gambar (Day 3).** 20 query, 8 di atas budget; satu pola berulang 9×. Perbaikan terjelas dan paling mudah dibuktikan lewat jumlah query.
2. **Layout admin: 9 query di tiap halaman (Day 3/4).** Berdampak pada 4 dari 10 journey sekaligus, jadi satu perbaikan memperbaiki banyak halaman.
3. **Dashboard admin: 22 query (Day 3/4).** Journey dengan query terbanyak dan waktu tertinggi; banyak COUNT dan `.any?` yang berpotensi digabung atau di-cache.

Dicatat tapi tidak dipilih: detail produk (13 query). Koreksi Day 3: tiga query `users` di sana adalah tiga batch `includes` yang sah (penulis komentar, balasan, ulasan), bukan N+1. Jumlah query produk dengan 135 komentar dan 68 ulasan tetap 13 (0 komentar: 6, 2 komentar: 9), jadi 13 adalah batas atas yang tetap.

## 8. Catatan Day 2 (index), bukti sejauh ini

Bukti di level query (`EXPLAIN (ANALYZE, BUFFERS)`):

| Index | Hasil |
|---|---|
| `products (created_at, id)` | `Seq Scan` 5.025 baris menjadi `Index Scan` 12 baris; 538 halaman menjadi 3; 2,46 ms menjadi 0,06 ms |
| trigram `name`, `description` (GIN) | kata populer ("Premium", 10% tabel): ±82 ms menjadi ±20 ms; kata langka ("4321"): 0,09 ms |
| `products (category_id, created_at)` | kategori terbesar di database besar: 228 halaman menjadi 15 |

Bukti di level halaman (`perf:compare baseline after-day2`, database kecil, ambang noise 15 ms): **tidak ada journey yang membaik di atas noise.** `catalog_search` turun dari 35,4 ke 24,8 ms, tetapi dua run kode identik juga berbeda sampai 13,6 ms, jadi selisih itu tidak bisa diklaim. Jumlah query tidak berubah di semua journey, dan itu wajar karena index tidak mengurangi jumlah query. Artinya manfaat index terbukti di level **query** (tabel di atas), sedangkan di level **halaman** butuh database besar untuk terlihat.

## 9. Day 3: N+1 dan pemuatan data (hasil sejauh ini)

Perbandingan `after-day2-repeat` (sebelum) dengan `day3-n1` (sesudah), database kecil, index Day 2 sama.

| Journey | Query sebelum | Query sesudah | Budget |
|---|---|---|---|
| home | 20 | **11** | 12: sekarang lulus |
| catalog | 6 | **5** | 7 |
| catalog_search | 6 | **5** | 7 |
| catalog_top_rated | 6 | **5** | 7 |
| catalog_category | 6 | 6 | 7 (satu query memang dipakai untuk mencari kategori terpilih) |

Penyebab dan perbaikan (query adalah bukti utama; selisih waktu masih di bawah noise 15 ms):
- Beranda, kartu "Pilihan Favorit": `product.image.attached?` dipanggil per kartu tanpa preload, sehingga 8 query. Perbaikan: `with_attached_image` pada daftar favorit.
- Beranda, produk terlaris: gambar dan kategori dimuat satu per satu. Perbaikan: preload di `Product.top_of_the_month`.
- Beranda dan katalog: `find_by(id: params[:category])` tetap menjalankan `WHERE id IS NULL` ketika filter kategori tidak dipakai. Perbaikan: lewati pencarian jika parameter kosong.
- `includes(:category)` pada daftar favorit dihapus karena kartu tidak menampilkan kategori; ia hanya menambah satu query.

Ukuran HTML tidak berubah (home 21,8 KB, catalog 22,3 KB sebelum dan sesudah), dan 48 test terkait lulus.

Detail produk diperiksa dan **bukan N+1** (lihat koreksi di atas). Layout admin dan dashboard admin dikerjakan setelah ini.

Hasil akhir Day 3 (`baseline` sebelum apa pun dibanding `day3-final`, database kecil):

| Journey | Query awal | Query akhir | Budget | Penyebab pengurangan |
|---|---|---|---|---|
| home | 20 | **11** | 12 | N+1 gambar favorit dan produk terlaris, lookup kategori kosong |
| catalog, search, top_rated | 6 | **5** | 7 | lookup kategori kosong |
| catalog_category | 6 | 6 | 7 | (satu query lookup kategori memang diperlukan) |
| product_detail | 13 | 13 | 13 | tidak ada N+1; budget direvisi dari 12 ke 13 setelah dibuktikan tidak tumbuh seiring data |
| admin_dashboard | 22 | **15** | 18 | ikon favorit/keranjang disembunyikan untuk admin (-2), tiga `empty?` ganda (-3), pendapatan dan jumlah order diturunkan dari data grafik (-2) |
| admin_orders, orders_status | 14 | **12** | 12 | ikon favorit/keranjang disembunyikan untuk admin |
| admin_audit_logs | 13 | **11** | 12 | idem |

Catatan kejujuran: lulusnya `product_detail` berasal dari revisi budget, bukan dari perbaikan kode. Waktu semua journey masih di bawah ambang noise 15 ms, jadi bukti perbaikan ada di jumlah query dan bukan di milidetik. Angka revenue dan jumlah order dashboard dibuktikan identik dengan cara lama pada periode 7, 30, dan 90 hari.

## 10. Keterbatasan yang diketahui

- Pengukuran di mode development, bukan production (tanpa eager load, tanpa compile aset produksi).
- Halaman publik diukur sebagai tamu; produk detail belum diukur sebagai pembeli yang login.
- Waktu di database kecil bergeser sampai ±14 ms antar-run walau kodenya sama; gunakan jumlah query sebagai bukti utama, dan database besar untuk waktu.
- Budget adalah keputusan awal yang perlu direvisi seiring data produksi nyata.
