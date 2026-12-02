# Desain: Pembayaran via Gateway Tiruan (callback bertanda tangan, idempotensi, kegagalan, pembatalan, refund)

Tanggal: 2026-11-30
Status: disetujui pemilik proyek (2026-11-30). Proyek murni untuk belajar: tanpa backfill data lama, dan tombol "Bayar online" disembunyikan di production selama gateway-nya masih tiruan.

## 1. Tujuan dan alasan

Pemilik proyek (sedang belajar) ingin aplikasi e-commerce ini punya alur pembayaran
yang "matang" seperti toko online sungguhan: callback dari penyedia pembayaran yang
ditandatangani, aman bila callback datang berulang (idempotensi), menangani pembayaran
gagal, pembatalan, dan refund.

Hari ini pembayaran hanya transfer manual: pelanggan unggah bukti, admin konfirmasi atau tolak
(`Payment`, `Admin::PaymentsController`). Tidak ada pihak luar yang bisa mengirim callback.
Maka dibangun **gateway tiruan di dalam aplikasi** yang berperilaku seperti gateway asli.
Pemilik proyek akan mengganti ke gateway asli (Midtrans/Xendit) **nanti**, jadi kode penerima
callback dan alur pesanan harus identik dengan yang dipakai untuk gateway asli.

Tujuan kedua sama pentingnya dengan fiturnya: **pembelajaran**. Tiap tahap dijelaskan
(konsep sebelum, penjelasan kode sesudah), dan tiap perilaku berbahaya (callback ganda, tanda
tangan palsu, callback terlambat) bisa dicoba sendiri lewat halaman gateway tiruan.

## 2. Goals, non-goals, anti-goals

**Goals**
- Pelanggan bisa membayar pesanan lewat gateway tiruan sebagai metode kedua, di samping transfer manual.
- Penerima callback memverifikasi tanda tangan HMAC dan menolak callback palsu atau basi.
- Callback yang sama boleh datang berkali-kali, hasilnya tetap sama (idempotensi).
- Pembayaran gagal atau kedaluwarsa tidak merusak pesanan, dan pelanggan bisa mencoba lagi.
- Pembatalan pesanan yang sudah dibayar menghasilkan refund, dan uang tidak pernah "hilang".
- Mengganti gateway tiruan dengan gateway asli hanya mengubah satu lapisan adapter.

**Non-goals**
- Integrasi gateway asli (nanti, permintaan terpisah).
- Refund sebagian, retur barang, pesanan `shipped`/`completed` dibatalkan (tetap tidak boleh).
- Mata uang selain rupiah bulat (integer), biaya admin gateway, pajak.
- Mengubah atau menghapus alur transfer manual yang sudah ada.

**Anti-goals** (gagal walau "jalan")
- Logika khusus gateway tiruan bocor ke penerima callback atau model pesanan, sehingga mengganti ke gateway asli menuntut bongkar-bongkar.
- Ada jalur yang membuat status pesanan atau uang berubah dua kali oleh callback yang sama.
- Callback tanpa tanda tangan valid sampai mengubah data apa pun.
- Pelanggan sudah membayar tetapi pesanan `canceled` tanpa refund.

## 3. Batasan

- Rails 8.1, PostgreSQL, Solid Queue (sudah ada), Minitest. Mengikuti gaya kode yang ada: teks UI dan komentar berbahasa Indonesia, jumlah uang integer rupiah.
- Alur lama harus tetap lulus tesnya: `Order#checkout`, `#cancel`, `#cancel_if_expired`, `ExpireUnpaidOrdersJob`, unggah bukti, konfirmasi admin.
- Aturan yang sudah ada: indeks unik "satu pembayaran aktif per pesanan", penguncian `with_lock` saat membatalkan, `awaiting_payment?`, dan `expired_unpaid`. Semuanya harus diperluas, bukan dilewati.
- Rahasia (secret HMAC, URL callback) dari ENV lewat dotenv, bukan hardcode.

## 4. Pendekatan yang dipertimbangkan

- **A. Gateway tiruan lewat HTTP sungguhan, dalam aplikasi yang sama (DIPILIH).** Halaman "bayar tiruan" dengan tombol Berhasil/Gagal/Kedaluwarsa menjadwalkan job yang mengirim POST bertanda tangan HMAC ke `/webhooks/payments`. Alasan dipilih: tanda tangan, retry, dan callback ganda benar-benar lewat jaringan, dan penerima callback sama dengan yang dipakai gateway asli.
- B. Gateway tiruan berupa class Ruby yang memanggil handler langsung. Lebih sederhana, tetapi tanda tangan jadi formalitas dan tidak ada pelajaran retry atau kegagalan jaringan. Ditolak karena itu inti tujuan belajar.
- C. Aplikasi terpisah sebagai gateway. Paling realistis tetapi dua aplikasi harus dijalankan. Ditolak karena terlalu berat.

Keputusan kecil yang diambil pengusul (bukan hasil diskusi, boleh dikoreksi): transfer manual dipertahankan sebagai metode pertama; urutan tahap seperti di bagian 8.

## 5. Desain

### 5.1 Lapisan adapter (`Gateway`)

Satu antarmuka, satu implementasi sekarang (`Gateway::Fake`), satu lagi nanti (`Gateway::Midtrans`).
`Gateway.current` dipilih dari konfigurasi.

- `create_charge(payment)` mengembalikan `external_id` dan `pay_url` (tujuan pengalihan pelanggan).
- `cancel_charge(payment)` membatalkan tagihan yang belum dibayar.
- `refund(refund)` meminta pengembalian dana, hasil akhirnya datang lewat callback.
- `parse_webhook(raw_body, headers)` memverifikasi tanda tangan, lalu mengembalikan **event internal** yang sudah dinormalisasi: `{ event_id:, type:, payment_external_id:, refund_external_id:, occurred_at: }`. Gagal verifikasi melempar `Gateway::InvalidSignature`.

Tipe event internal: `payment.paid`, `payment.failed`, `payment.expired`, `refund.succeeded`, `refund.failed`.
Penerima callback dan model hanya mengenal event internal ini. Format mentah gateway hanya diketahui adapter.

### 5.2 Tanda tangan callback (belajar: autentikasi pesan)

- Header `X-Gateway-Signature: t=<unix_ts>,v1=<hex>`. `v1 = HMAC-SHA256(secret, "#{t}.#{raw_body}")`.
- Penerima membaca `request.raw_post` (byte persis seperti dikirim, bukan hasil parse JSON), menghitung ulang, lalu membandingkan dengan `ActiveSupport::SecurityUtils.secure_compare` (waktu konstan).
- Menolak bila `t` lebih tua dari 5 menit atau terlalu di depan (cegah replay). Menolak (401) bila tanda tangan salah. Tidak ada perubahan data pada penolakan.
- Secret dari `GATEWAY_WEBHOOK_SECRET`.
- Pengendali webhook melewati login dan proteksi CSRF (gateway bukan browser), dan keamanannya sepenuhnya dari tanda tangan.

### 5.3 Idempotensi (belajar: "at-least-once delivery")

Gateway mengirim callback minimal sekali, jadi bisa dua kali atau tidak berurutan. Dua lapis pertahanan:

1. **Tabel `webhook_events`** dengan indeks unik `(provider, event_id)`. Penerima mencoba `INSERT` dulu. Bila bentrok unik berarti event sudah pernah diterima, balas 200 tanpa berbuat apa-apa. Kolom: provider, event_id, tipe, payload, outcome (`applied`/`duplicate`/`ignored`), received_at, processed_at.
2. **Mesin status yang menolak transisi tidak sah.** Contoh `payment.failed` yang datang setelah `payment.paid` dicatat `ignored`, tidak diterapkan. Ini juga melindungi dari callback tidak berurutan walau `event_id`-nya baru.

Perubahan status pesanan dan pembayaran dilakukan dalam satu transaksi dengan `order.with_lock` (pola yang sudah dipakai `Order#cancel`).
Pembuatan tagihan pun idempoten: `Payment` punya `external_id` unik, dan indeks "satu pembayaran aktif per pesanan" diperluas ke status baru, jadi klik ganda "Bayar" tidak membuat dua tagihan.

### 5.4 Model data (perubahan)

- `payments`: tambah `method` (manual atau gateway), `external_id` (unik, boleh null untuk manual), `failure_reason`, `paid_at`. Status baru selain yang ada (`submitted`, `confirmed`, `rejected`): `waiting` (tagihan dibuat, menunggu callback), `failed`, `expired`, `canceled`.
  Indeks "satu pembayaran aktif per pesanan" diperluas mencakup `waiting`. Validasi `proof` dan `sender_*` hanya berlaku untuk metode manual.
- `webhook_events`: seperti 5.3.
- `refunds`: order, payment, amount (rupiah bulat, sama dengan jumlah pembayaran), status (`requested`, `succeeded`, `failed`), reason, external_id, requested_at, processed_at. Untuk pembayaran manual, refund dicatat admin secara manual (transfer balik dilakukan di luar aplikasi) lalu ditandai `succeeded` dengan catatan.
- Status `Order` tetap (`pending/paid/shipped/completed/canceled`). Status uang kembali dibaca dari `refunds`, bukan status pesanan baru.

### 5.5 Gateway tiruan (`FakeGateway`)

- Halaman `/fake_gateway/charges/:external_id`: menampilkan jumlah, dan tombol **Bayar berhasil**, **Gagal** (pilih alasan), **Kedaluwarsa**. Tombol **Kirim ulang callback terakhir** dan **Kirim tidak berurutan** ada untuk mencoba idempotensi dan mesin status.
- Halaman ini hanya terpasang bila konfigurasi gateway = tiruan, dan tidak terpasang di production.
- Setiap aksi menyimpan keadaan tagihan tiruan, lalu menjadwalkan `FakeGateway::DeliverWebhookJob`. Job membuat payload JSON, menandatangani, lalu `POST` ke `GATEWAY_WEBHOOK_URL` (default `http://localhost:3000/webhooks/payments`). Bila balasan bukan 2xx atau koneksi gagal, job mencoba lagi dengan backoff (`retry_on`), meniru retry gateway asli.
- Refund tiruan: `Gateway::Fake#refund` menandai refund diproses lalu mengirim `refund.succeeded` (atau `refund.failed`) secara asinkron.
- Pembatalan tagihan tiruan (`cancel_charge`): setelah itu tombol bayar tidak berfungsi.

### 5.6 Alur per skenario

- **Bayar sukses:** pelanggan pilih "Bayar online" → `Payment(waiting)` dibuat + `create_charge` → pelanggan dialihkan ke `pay_url` → klik Berhasil → callback `payment.paid` → pembayaran `confirmed`, pesanan `paid`.
- **Gagal / kedaluwarsa:** callback `payment.failed` atau `payment.expired` → pembayaran `failed`/`expired`, pesanan tetap `pending`, pelanggan melihat alasan dan bisa membuat pembayaran baru selama belum melewati batas waktu pesanan.
- **Pelanggan membatalkan** pesanan `pending` dengan tagihan `waiting`: tagihan dibatalkan di gateway lalu stok dikembalikan (logika `Order#cancel` yang ada). Tidak ada uang bergerak, jadi tidak ada refund.
- **Batas waktu pesanan lewat** (`ExpireUnpaidOrdersJob`): pesanan `pending` dibatalkan. Tagihan `waiting` ikut dibatalkan. Bukti manual yang menunggu verifikasi tetap melindungi pesanan seperti sekarang.
- **Pembayaran terlambat:** callback `payment.paid` datang untuk pesanan yang sudah `canceled`. Pembayaran dicatat `confirmed` dan **refund otomatis dibuat**, sehingga invarian "tidak ada uang hilang" terjaga. Skenario ini dapat dicoba lewat gateway tiruan.
- **Admin membatalkan pesanan `paid`:** `Order#cancel` mengembalikan stok, lalu membuat `Refund(requested)` untuk pembayaran yang `confirmed`. Gateway memproses, callback `refund.succeeded` menandai `succeeded`. Bila `refund.failed`, refund `failed` dan muncul di admin supaya bisa diulang atau diselesaikan manual.
- **Pembatalan oleh pelanggan** tetap hanya untuk pesanan yang menunggu pembayaran (aturan sekarang), diperluas agar tagihan `waiting` dianggap menunggu pembayaran.

### 5.6a Tabel transisi callback (keputusan pengusul, setelah builder check)

Prinsip: **status pesanan adalah sumber kebenaran**, gateway hanya memberi tahu. Uang yang masuk
tetapi tidak membayar pesanan tidak pernah dibiarkan: selalu dicatat lalu di-refund otomatis.

`payment.paid` (pembayaran → `confirmed` bila belum):

| Keadaan saat callback tiba | Hasil |
|---|---|
| Pembayaran `waiting`, pesanan `pending` | Terapkan: pembayaran `confirmed`, pesanan `paid` |
| Pembayaran `failed`/`expired`/`canceled` (karena callback telat atau `cancel_charge` kalah balapan), pesanan `pending` | Terapkan seperti baris pertama, karena uang sungguh masuk dan pesanan masih bisa dipenuhi |
| Pesanan `canceled` | Catat `confirmed` + **refund otomatis** |
| Pesanan sudah `paid`/`shipped`/`completed` lewat pembayaran lain (misal transfer manual) | Catat `confirmed` + **refund otomatis** (pembayaran ganda) |
| Pembayaran sudah `confirmed` (callback ulang dengan `event_id` baru) | `ignored` |

`payment.failed` / `payment.expired`: hanya berlaku bila pembayaran `waiting`; selain itu `ignored`
(termasuk setelah `confirmed`).
`refund.succeeded` / `refund.failed`: hanya berlaku bila refund `requested`; selain itu `ignored`.

Karena itu invarian 4 diperlebar (lihat bagian 6): pembayaran `confirmed` yang **tidak** membayar
pesanannya, yaitu pesanan `canceled` atau pembayaran ganda, selalu punya refund.

### 5.6b Aturan refund (keputusan pengusul)

- Satu pembayaran `confirmed` boleh punya paling banyak **satu refund aktif** (`requested` atau `succeeded`), dijaga indeks unik parsial seperti pola `payments_one_active_per_order`. Klik ganda dan balapan antara pembatalan admin dan refund otomatis tidak menghasilkan dua refund.
- **Mengulang refund = baris `Refund` baru** setelah yang lama `failed`. Riwayat kegagalan tetap tersimpan.
- Refund yang `requested` tetapi callback tidak kunjung datang: di halaman admin muncul penanda "menunggu lebih dari N jam" dengan tombol **cek ulang/ulangi** dan **tandai selesai manual** (dengan catatan). Tidak ada penutupan otomatis, karena menebak uang sudah kembali berbahaya.

### 5.6c Panggilan ke gateway saat membatalkan (keputusan pengusul)

- Panggilan ke gateway (`cancel_charge`, `refund`) dilakukan **setelah transaksi database commit**, tidak di dalam `with_lock`, karena panggilan jaringan yang lambat tidak boleh menahan kunci baris.
- Pembatalan pesanan **tidak diblokir** oleh kegagalan `cancel_charge`. Pesanan tetap `canceled`; bila pelanggan telanjur membayar tagihan itu, aturan "pembayaran terlambat" di atas yang menyelamatkan (refund otomatis). Begitu juga untuk gateway asli kelak.
- Bila panggilan `refund` ke gateway gagal (error jaringan), `Refund` tetap `requested` dan sebuah job mencoba mengirim ulang dengan backoff. Idempotensi ke sisi gateway memakai `external_id` refund yang dibuat sebelum pengiriman, sehingga pengiriman ulang tidak membuat refund ganda di gateway.

### 5.7 Antarmuka

- Halaman pesanan pelanggan: pilihan metode (transfer manual atau bayar online), status pembayaran terbaru dengan alasan gagal, status refund bila ada.
- Halaman pesanan admin: daftar pembayaran dan refund, tombol tandai refund manual selesai, dan daftar `webhook_events` terakhir untuk pesanan itu (alat belajar dan debug).
- Teks UI berbahasa Indonesia mengikuti halaman yang ada.

## 6. Invarian yang harus selalu benar (dijadikan tes)

1. Callback dengan `event_id` sama diterapkan paling banyak sekali.
2. Callback tanpa tanda tangan valid atau dengan timestamp basi tidak mengubah data apa pun.
3. Tidak ada dua pembayaran aktif untuk satu pesanan.
4. Pembayaran `confirmed` yang tidak membayar pesanannya (pesanan `canceled`, atau pembayaran ganda) selalu punya refund aktif (`requested` atau `succeeded`), kecuali refund terakhirnya `failed` dan masih menunggu tindakan admin, yang harus tampil di daftar admin.
5. Stok dikembalikan paling banyak sekali per pesanan.
6. Callback tidak berurutan tidak memundurkan status.

## 7. Pengujian

Minitest, mengikuti struktur `test/` yang ada. Pengerjaan test-first per tahap. Cakupan wajib: verifikasi tanda tangan (benar, salah, basi, body diubah), callback ganda, tidak berurutan, gagal lalu coba lagi, kedaluwarsa, pembatalan di tiap status, bayar terlambat memicu refund otomatis, refund gagal, job pengiriman retry. Tes lama harus tetap hijau.

## 8. Tahap pengerjaan

1. Adapter, `Gateway::Fake`, halaman gateway tiruan, job pengiriman, penerima callback + tanda tangan, pembayaran sukses.
2. Idempotensi: `webhook_events`, mesin status, callback tidak berurutan.
3. Pembayaran gagal dan kedaluwarsa, coba lagi, perluasan `expired_unpaid`.
4. Pembatalan: batalkan tagihan, bayar terlambat.
5. Refund: model `Refund`, refund otomatis dan manual, antarmuka admin.

Tiap tahap berdiri sendiri, bisa diuji dan di-review sebelum lanjut. Rencana implementasi per tahap ditulis setelah dokumen ini disetujui.

## 9. Diserahkan ke pembangun

Nama kolom dan route persisnya, tata letak tampilan, interval backoff retry, format payload JSON tiruan, dan struktur direktori kode adapter, selama invarian bagian 6 terjaga.
