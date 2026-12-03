# Chat Pribadi Pembeli–Penjual (Real-time) — Desain

Tanggal: 2026-11-30. Status: menunggu persetujuan pemilik.

## Tujuan dan alasan
Pembeli ingin bertanya langsung ke toko (soal produk, pesanan, atau hal umum) dan mendapat balasan tanpa me-reload halaman. Percakapan bersifat pribadi: hanya pembeli itu dan admin yang bisa membacanya. Fitur ini juga bahan belajar Rails untuk pemilik proyek (Action Cable, Turbo Streams, Stimulus, izin akses), jadi polanya harus mudah diikuti dan mirip kode yang sudah ada.

Konteks toko: toko tunggal. "Penjual" = user ber-peran `admin` (semua admin berbagi satu kotak masuk). Toko multi-store baru direncanakan nanti.

## Keputusan pemilik
- Penjual = admin untuk saat ini; multi-store nanti.
- **Satu percakapan per pembeli** (pendekatan A). Tombol masuk dari tiga tempat: navbar ("Chat dengan toko"), halaman produk ("Tanya penjual"), dan halaman pesanan ("Tanya soal pesanan ini"). Dari produk/pesanan, pesan diberi label konteks ("Tentang: Kemeja Biru" / "Tentang: Pesanan #12").
- Redis sudah dimiliki pemilik (container Docker `redis-dev`, port 6379); dipakai di development.

## Bukan tujuan
- Lampiran/foto/file, edit atau hapus pesan, indikator "sedang mengetik", status online, centang "dibaca" per pesan.
- Notifikasi email/push, dan pencarian dalam percakapan.
- Multi-store (tidak ada tabel/kolom toko sekarang; nanti cukup menambah `store_id` di `conversations`).
- Memuat riwayat lebih lama dari batas yang ditampilkan (lihat Risiko).
- Penugasan percakapan ke admin tertentu.

## Anti-tujuan (dianggap gagal walau secara teknis jalan)
- Pembeli A bisa membaca atau ikut menerima siaran percakapan pembeli B.
- Pembeli melampirkan pesanan milik orang lain sebagai konteks (admin lalu melihat data orang lain atas nama pembeli itu).
- Parameter konteks dari form dipakai untuk memuat kelas sembarang (`constantize` dari input).
- Teks pesan dirender sebagai HTML mentah (XSS).
- Pesan baru baru terlihat setelah halaman di-reload (inti fitur gagal).
- Pesan muncul ganda di layar pengirim.
- Pengunjung yang belum login bisa mengirim atau membaca pesan.
- Pesan yang diketik admin tampil seolah dikirim pembeli, atau sebaliknya.

## Pendekatan yang dipertimbangkan

**Bentuk data (dipilih pemilik: A).**
- **A. Satu percakapan per pembeli, pesan membawa konteks opsional (dipilih).** Inbox admin sederhana (satu baris per pembeli); mudah dikembangkan ke multi-store.
- B. Percakapan terpisah per konteks (umum / per produk / per pesanan). Ditolak pemilik: inbox lebih ramai, logika cari-atau-buat thread dan status belum dibaca lebih banyak.

**Cara siaran real-time (pilihan saya, belum disebut pemilik).**
- **Turbo Streams lewat Action Cable (dipilih).** Model `Message` menyiarkan dirinya (`after_create_commit`), halaman berlangganan dengan `turbo_stream_from`. Nyaris tanpa JavaScript buatan sendiri; pola paling umum di Rails 8.
- Channel Action Cable buatan sendiri + Stimulus + paket `@rails/actioncable`. Ditolak: lebih banyak JavaScript dan kode pelanggan, tanpa keuntungan berarti untuk kebutuhan ini. Kelebihannya, izin bisa dicek eksplisit per langganan. Dengan Turbo Streams, keamanan bergantung pada nama stream yang bertanda tangan (signed) dan hanya dicetak di halaman yang sudah lolos pengecekan akses; koneksi sendiri sudah wajib login (`ApplicationCable::Connection` sudah ada).

## Desain (pilihan saya, belum disebut pemilik secara rinci)

### Data
- **`conversations`**: `user_id` (wajib, indeks **unik**, FK; pembeli pemilik percakapan), `last_message_at` (datetime; untuk mengurutkan inbox admin), timestamps. Dibuat saat pembeli pertama kali membuka chat (`find_or_create_by`).
- **`messages`**: `conversation_id` (wajib, FK), `user_id` (pengirim, wajib, FK), `body` (text, wajib), `context_type` + `context_id` (nullable; hanya `Product` atau `Order`), `read_at` (datetime, nullable; dipakai tahap 2), timestamps. Indeks `[conversation_id, created_at]`.

### Model
- `Conversation`: `belongs_to :user`, `has_many :messages, dependent: :destroy`. `User has_one :conversation, dependent: :destroy`.
- `Message`: `belongs_to :conversation`, `belongs_to :user`, `belongs_to :context, polymorphic: true, optional: true`.
  - `MAX_BODY = 1000` (sama dengan komentar/ulasan); `normalizes :body` memangkas spasi tepi; `body` wajib dan maksimal `MAX_BODY`.
  - Pengirim harus pembeli pemilik percakapan atau seorang admin.
  - Konteks hanya boleh `Product` atau `Order`; kalau `Order`, harus milik pembeli pemilik percakapan. Pesan dari admin tidak membawa konteks.
  - `after_create_commit`: perbarui `conversation.last_message_at` dan siarkan pesan (`broadcast_append_to conversation`).
- `Product`/`Order` dihapus: konteks bisa menggantung; tampilan harus menangani `context` kosong (tulis "Produk/Pesanan sudah tidak tersedia"). `Product` bisa dihapus admin, jadi ini nyata.

### Rute dan controller
- Pembeli: `resource :conversation, only: :show` (URL `/conversation`; tanpa id, jadi tidak ada cara meminta percakapan orang lain) dengan `resources :messages, only: :create` di dalamnya.
  - `show` menerima `?product_id=` atau `?order_id=` opsional untuk mengisi label konteks pada form. Order dicari lewat `current_user.orders` (otomatis menolak pesanan orang lain).
  - `create` menerima `message[body]` dan `product_id`/`order_id` tersembunyi. Memakai id, bukan nama kelas, agar tidak ada `constantize` dari input.
  - Wajib login (`Authentication` yang sudah ada). `rate_limit` mengikuti `CommentsController` (10 per menit per user).
  - Admin yang membuka `/conversation` dialihkan ke inbox admin.
- Admin: `namespace :admin { resources :conversations, only: %i[index show] { resources :messages, only: :create } }`, mewarisi `Admin::BaseController` (otomatis `require_admin`).

### Real-time (Turbo Streams + Action Cable)
- Halaman chat (pembeli dan admin) memuat `turbo_stream_from conversation`, dan daftar pesan di elemen dengan id tetap (mis. `messages`).
- Respons `create` menambahkan pesan itu ke layar pengirim (supaya tetap tampil bila WebSocket atau Redis mati) dengan `id` elemen yang sama seperti siaran, sehingga Turbo mengganti, bukan menggandakan, salinan yang datang lewat siaran. (Diubah setelah review akhir, disetujui pemilik.)
- **Posisi gelembung** (kiri/kanan) tidak boleh bergantung pada siapa yang melihat, karena siaran berisi HTML yang sama untuk semua pelanggan. Gelembung diberi kelas berdasarkan peran pengirim (`bubble-customer` / `bubble-admin`), dan wadah halaman memberi `data-viewer="customer|admin"`; CSS menentukan sisi. Tanpa JavaScript.
- Satu controller Stimulus kecil: menggulir daftar ke pesan terbaru saat halaman dibuka dan saat pesan baru masuk; mengosongkan textarea setelah kirim berhasil.
- Isi pesan dirender `simple_format(h(body))`, tidak pernah `raw`/`html_safe`.
- Daftar menampilkan 50 pesan terakhir.

### Konfigurasi
- `config/cable.yml`, bagian development: `adapter: redis`, `url` dari `ENV["REDIS_URL"]` dengan default `redis://localhost:6379/1`, `channel_prefix` khusus aplikasi. Gem `redis` sudah ada. Test tetap `test`. Produksi tidak diubah (`solid_cable`; database `cable` sudah terdaftar di `database.yml`; pemasangannya saat deploy di luar lingkup fitur ini).

### Tampilan
- Navbar: ikon "Chat" (untuk user biasa → `/conversation`; untuk admin → inbox admin). Pengunjung yang belum login diarahkan ke login lewat mekanisme yang ada.
- Halaman produk: tombol "Tanya penjual" → `/conversation?product_id=…`. Halaman pesanan pembeli: "Tanya soal pesanan ini" → `/conversation?order_id=…`.
- Sidebar admin: item "Chat" → inbox.
- Halaman chat pembeli: judul "Chat dengan toko", daftar gelembung (nama pengirim ditampilkan sebagai "Toko" untuk pesan admin), form textarea + tombol Kirim; kalau ada konteks dari URL, chip "Tentang: …" di atas form (bisa dihapus dengan mengosongkan lewat tautan "tanpa konteks").
- Halaman chat admin: nama dan email pembeli di atas, gelembung, form balas. Di samping nama pembeli ada tautan ke halaman pelanggan itu di admin (`admin_customer_path`, yang sudah memuat daftar pesanannya dengan tautan ke `admin_order_path`), supaya admin tetap bisa membuka pesanan yang dimaksud.
- **Label konteks (keputusan saya, setelah pemeriksaan pembaca):** siaran memakai satu partial untuk semua pelanggan, jadi label harus sama bagi pembeli dan admin, baik pada pesan lama maupun pesan yang baru masuk. Label produk menaut ke halaman produk publik (dibuka oleh keduanya). Label pesanan berupa teks biasa ("Tentang: Pesanan #12") karena tautan pembeli (`order_path`) dan tautan admin (`admin_order_path`) berbeda. Alternatif yang ditolak: menyisipkan dua tautan lalu menyembunyikan salah satunya dengan CSS (URL admin ikut terkirim ke HTML pembeli), atau satu stream siaran per peran (kode jauh lebih rumit).

### Pembagian tahap
- **Tahap 1 (inti):** migrasi, model + tes, halaman chat pembeli, halaman chat admin per percakapan, siaran real-time dua arah, tiga pintu masuk, konfigurasi Redis dev.
- **Tahap 2:** inbox admin (`index`) yang ikut hidup (percakapan naik ke atas saat ada pesan baru), penanda belum dibaca (`read_at`) di kedua sisi: lencana di sidebar admin dan di ikon Chat navbar pembeli. `read_at` bersifat umum: pesan dari pembeli dibaca oleh admin mana pun yang membuka percakapan, pesan dari admin dibaca oleh pembeli saat membuka `/conversation`; membuka halaman menandai pesan lawan bicara sebagai dibaca. Lencana diperbarui saat halaman dimuat, tidak live. Kolom `read_at` dibuat sejak migrasi tahap 1 (tidak dipakai dulu) supaya tidak perlu migrasi lagi. Rencana implementasi pertama hanya mencakup tahap 1; tahap 2 direncanakan setelah tahap 1 selesai.
  - Catatan: sampai tahap 2, admin harus membuka daftar percakapan secara manual untuk tahu ada pesan baru. Di tahap 1 inbox tetap ada (daftar sederhana urut `last_message_at`) tetapi tidak live.

### Pengujian
- Model: pesan kosong atau lebih dari 1000 karakter ditolak; spasi saja ditolak; konteks `Order` milik orang lain ditolak; konteks selain `Product`/`Order` ditolak; pengirim yang bukan pemilik dan bukan admin ditolak; satu percakapan per pembeli.
- Controller: wajib login; pembeli hanya bisa membuka percakapan sendiri; pembeli tidak bisa membuka rute admin; `?order_id=` milik orang lain diabaikan atau ditolak; `<script>` tampil sebagai teks; rate limit.
- Siaran: setelah `create`, siaran terkirim ke stream percakapan itu (`assert_turbo_stream_broadcasts`).

## Risiko yang diterima
- Hanya 50 pesan terakhir yang tampil; pesan lebih lama tersimpan tetapi belum bisa dibuka (tambah tombol "muat lebih lama" kalau terasa perlu).
- Siaran tidak menyimpan antrean: pesan yang datang saat halaman tertutup tidak "dipush"; ia terlihat saat halaman dibuka lagi (data tetap di database).
- Tahap 1 belum memberi tahu admin ada pesan baru kecuali halaman percakapannya sedang terbuka.

## Cara kerja
Dikerjakan bertahap sambil belajar, seperti fitur rating: pemilik menulis kode, saya menjelaskan tiap langkah, mengecek, dan menjalankan tes. Urutan tahap 1: konfigurasi Redis → migrasi → model + tes → controller + rute → tampilan + siaran + Stimulus.

## Diserahkan ke pembuat
Nama kelas CSS dan tampilan gelembung (Bootstrap yang sudah ada), teks pesan error dan label, nama persis kolom/method, letak tombol di halaman produk/pesanan, urutan pesan (lama→baru), dan bentuk partial.
