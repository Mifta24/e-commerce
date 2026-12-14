# Laporan Komentar dan Kontrol Penyalahgunaan — Desain Singkat

Tanggal: 2026-12-14. Status: disetujui pemilik (pilihan B, 2026-12-14).

Tahap lanjutan dari [diskusi produk](2026-11-25-product-discussions-design.md), yang sengaja menunda tombol "Laporkan".

## Tujuan dan alasan
Admin kini hanya tahu ada komentar bermasalah kalau membuka daftar sendiri, dan penulis nakal tetap bebas menulis lagi setelah komentarnya disembunyikan. Tahap ini memberi pembeli cara melapor, memberi admin antrean kerja, dan memberi admin cara menghentikan penulis. Fitur ini juga bahan belajar Rails untuk pemilik proyek (pemilik mengetik kodenya sendiri), jadi pola harus mudah diikuti dan mirip kode yang sudah ada (`Favorite`, `Rating`, `Admin::Comments`).

## Bukan tujuan
- Filter kata kasar, deteksi komentar duplikat (pilihan C, ditunda).
- Melaporkan rating, pesan chat, atau pengguna (pola ini bisa dipakai ulang nanti, tapi tidak dikerjakan sekarang).
- Banding dari pengguna yang dibisukan, masa bisu otomatis berakhir, riwayat tindakan admin (audit log), notifikasi ke pelapor atau terlapor.
- Melapor ulang komentar yang laporannya sudah diselesaikan oleh admin.

## Anti-tujuan (dianggap gagal walau secara teknis jalan)
- Satu orang bisa melapor berkali-kali dan memicu sembunyi otomatis sendirian.
- Pengunjung yang belum login bisa melapor.
- Pengguna yang dibisukan masih bisa membuat komentar atau balasan.
- Komentar yang sudah dipulihkan admin langsung tersembunyi lagi karena laporan lama masih dihitung.

## Pendekatan yang dipertimbangkan
Cakupan kontrol penyalahgunaan (pemilik memilih B):
1. **A. Laporan saja.** Paling ringan, tapi penulis nakal tidak tersentuh.
2. **B. Laporan + bisukan pengguna (dipilih).** Menambah satu kolom, satu pengecekan, dan satu aksi admin; cukup menutup lubang di atas.
3. **C. B + filter kata dan deteksi duplikat.** Menambah dua topik terpisah; ditunda.

Bentuk antrean admin: halaman "Laporan" terpisah (dipilih) dibanding sekadar filter `?reported=1` di halaman Diskusi. Halaman terpisah memberi badge jumlah laporan di sidebar dan antrean yang jelas, mengikuti `Retur`.

## Desain

**Data.**
- Tabel `comment_reports`: `user_id` (pelapor, wajib), `comment_id` (wajib), `reason` (integer enum, wajib), `note` (string, boleh kosong, maksimal 300), `status` (integer, default 0), timestamps. Indeks unik `[user_id, comment_id]`, indeks `[comment_id, status]`.
- Kolom baru `users.muted_at` (datetime, boleh kosong). Terisi berarti pengguna dibisukan.

**Model.**
- `CommentReport`: `belongs_to :user`, `belongs_to :comment`; `enum :reason, { spam: 0, abusive: 1, irrelevant: 2, other: 3 }`; `enum :status, { pending: 0, resolved: 1 }`. Validasi: alasan wajib; `note` maksimal 300; satu pengguna satu laporan per komentar (validasi unik, dijaga juga oleh indeks unik); pelapor bukan penulis komentar; komentar yang dilaporkan harus `visible`.
- `Comment`: `has_many :reports, class_name: "CommentReport", dependent: :destroy`; konstanta `REPORT_THRESHOLD = 3`; scope `reported` (punya laporan `pending`); `hide_if_reported!` menyembunyikan komentar bila jumlah laporan `pending` mencapai ambang; `resolve_reports!` mengubah semua laporan `pending` miliknya menjadi `resolved`.
- `CommentReport` memanggil `comment.hide_if_reported!` setelah dibuat (`after_create_commit`).
- `User`: `has_many :comment_reports, dependent: :destroy`; `muted?`, `mute!`, `unmute!`.

**Aturan alur.**
- Ambang: 3 laporan `pending` dari orang berbeda menyembunyikan komentar otomatis. Admin tetap bisa memulihkannya.
- Setiap tindakan admin pada komentar (sembunyikan, pulihkan, abaikan, bisukan penulis) menyelesaikan laporan `pending` komentar itu, sehingga hitungan mulai dari nol. Ini mencegah komentar yang dipulihkan langsung tersembunyi lagi.
- "Bisukan penulis" mengisi `muted_at` penulis, menyembunyikan komentar itu, dan menyelesaikan laporannya. "Buka bisu" ada di halaman detail pelanggan admin.

**Rute.**
- Publik: `resources :comments, only: [] do resources :reports, only: :create, controller: "comment_reports" end` → `POST /comments/:comment_id/reports`.
- Admin: `resources :comment_reports, only: :index`; di `admin/comments` tambah aksi member `patch :dismiss_reports` dan `patch :mute_author` (di samping `hide`/`restore`); di `admin/customers` tambah member `patch :unmute`.

**Controller.**
- `CommentReportsController#create`: wajib login; mencari komentar; membuat laporan atas nama `current_user`; redirect kembali ke bagian diskusi produk dengan notice atau alert. `rate_limit` 10 per menit per pengguna (pola yang sama dengan `CommentsController`).
- `CommentsController#create`: menolak pengguna yang `muted?` dengan alert "Akun Anda dibatasi dan tidak dapat berkomentar." tanpa membuat komentar.
- `Admin::CommentReportsController#index`: daftar komentar yang punya laporan `pending`, urut jumlah laporan terbanyak, dengan kaminari; memuat penulis, produk, dan laporan tanpa N+1.
- `Admin::CommentsController`: `hide` dan `restore` kini juga memanggil `resolve_reports!`; tambah `dismiss_reports` dan `mute_author`.
- `Admin::CustomersController#unmute`.

**Tampilan.**
- Tiap komentar yang `visible` milik orang lain, untuk pengguna login, punya tautan kecil "Laporkan" yang membuka formulir lipat (`<details>`, seperti "Balas") berisi pilihan alasan, catatan opsional, dan tombol kirim. Pengguna yang sudah melapor komentar itu melihat teks "Sudah dilaporkan" sebagai ganti tautan.
- Admin: halaman "Laporan" di sidebar (ikon `flag`, badge jumlah komentar yang dilaporkan), berisi tabel: komentar (dipotong), penulis, produk, jumlah laporan, ringkasan alasan, dan tombol Abaikan, Sembunyikan, Bisukan penulis. Halaman detail pelanggan menampilkan status "Dibisukan" dengan tombol "Buka bisu" bila `muted?`.

**Pengujian (minitest).** Model: validasi laporan (alasan, unik per pengguna, bukan komentar sendiri, komentar harus tampil), `hide_if_reported!` di bawah dan di ambang batas, `resolve_reports!`, `User#muted?`. Controller: tamu ditolak melapor, laporan ganda ditolak, laporan ke-3 menyembunyikan komentar, pengguna dibisukan tidak bisa berkomentar, non-admin tidak bisa memakai aksi admin, admin: abaikan/sembunyikan/pulihkan/bisukan/buka bisu bekerja dan menyelesaikan laporan. Tampilan: tautan "Laporkan" tidak muncul untuk tamu dan komentar sendiri.

## Pilihan saya (silakan dikoreksi)
- Nama enum dan aksi berbahasa Inggris, mengikuti kode diskusi yang sudah ada (`visible`/`hidden`, `hide`/`restore`); teks tampilan berbahasa Indonesia.
- Bisukan penulis ikut menyembunyikan komentar yang dilaporkan.
- Pelapor yang laporannya sudah `resolved` tidak bisa melapor komentar yang sama lagi (konsekuensi indeks unik).
- Pengguna yang dibisukan tetap bisa melapor dan membaca; hanya menulis komentar yang diblokir.
- Pelaporan hanya untuk komentar, bukan rating.
- Catatan pelapor opsional, maksimal 300 karakter, di-escape saat ditampilkan.

## Diserahkan ke pembangun
Nama persis helper, kelas CSS, dan ikon mengikuti gaya yang sudah ada di tampilan. Cara membuat data dan sesi login untuk tes mengikuti `test/test_helpers` dan pola di `test/controllers/comments_controller_test.rb`.
