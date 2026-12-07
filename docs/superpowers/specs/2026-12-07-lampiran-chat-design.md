# Lampiran Foto pada Chat — Desain (pendek)

Tanggal: 2026-12-07. Status: menunggu persetujuan pemilik. Melanjutkan [chat pembeli–penjual](2026-11-30-chat-pembeli-penjual-design.md) yang sudah ada di `main`.

## Tujuan dan alasan
Pembeli ingin mengirim **foto produk dan bukti transfer** lewat chat dengan toko. Pemilik juga ingin belajar cara kerja lampiran (Active Storage) lewat fitur ini. Bukti transfer memuat nama dan nomor rekening, jadi **hanya peserta percakapan (pembeli pemilik chat dan admin) yang boleh membuka fotonya**.

## Pendekatan yang dipertimbangkan
- **A. Tautan bawaan Active Storage.** Kode paling sedikit, tetapi siapa pun yang memegang tautan bisa membuka foto tanpa login. Ditolak: tidak cocok untuk bukti transfer.
- **B. Foto disajikan lewat controller buatan sendiri (dipilih pemilik).** Setiap permintaan dicek: pemilik percakapan atau admin. Kode lebih banyak, tetapi tautan yang bocor tidak berguna bagi orang lain.
- Direct upload dengan progress bar: ditunda, terlalu banyak bagian bergerak untuk fitur ini.

## Keputusan (usulan saya, disetujui bila dokumen ini disetujui)
- Satu **foto per pesan**, JPG/PNG/WebP, **maksimal 5 MB** (sama dengan bukti transfer dan foto retur yang sudah ada). Dicek dari `content_type` dan `byte_size` seperti `Payment#proof_must_be_valid`.
- Pembeli **dan** admin boleh mengirim foto (form dipakai bersama).
- Pesan **boleh tanpa teks** bila ada foto. Tanpa teks dan tanpa foto tetap ditolak dengan alasan "Pesan atau foto harus diisi". Batas 1000 karakter tetap.
- `Message has_one_attached :photo`. Model, bukan database, yang menjadi sumber aturan.
- **Penyajian:** satu rute `show` untuk foto sebuah pesan (`GET`), dengan dua ukuran: kecil di dalam gelembung, asli saat diklik (buka di tab baru). Controller mencari pesan **hanya dalam lingkup yang boleh dilihat user** (admin: semua; pembeli: pesan percakapannya sendiri). Di luar itu menjawab **404**, bukan 403, agar keberadaan pesan tidak bocor. Tamu diarahkan ke login. Berkas disajikan dengan tipe isi yang sudah divalidasi (hanya gambar raster, tidak ada SVG/HTML), `disposition: inline`, `nosniff`, dan `Cache-Control: private`.
- **Tidak ada `url_for(photo)` di tampilan mana pun**, supaya alamat permanen Active Storage tidak pernah tercetak ke halaman atau siaran. Gelembung memakai helper rute buatan sendiri, jadi partial yang sama tetap cocok untuk pembeli dan admin dan untuk siaran real-time.
- Form: field file (`accept` JPG/PNG/WebP), `multipart`, textarea tidak lagi `required`. Stimulus `reset` sudah mengosongkan form (termasuk field file). Kedua controller `create` mengizinkan `message[photo]`.
- Siaran dan respons Turbo tidak berubah bentuknya: pesan yang punya foto disiarkan memakai partial yang sama.

## Tujuan, bukan-tujuan, anti-tujuan
- **Tujuan:** foto terkirim dan tampil di kedua layar secara real-time; hanya peserta yang bisa melihatnya; pesan teks biasa tetap bekerja seperti sekarang.
- **Bukan-tujuan:** banyak foto per pesan, PDF/dokumen, progress bar unggah, lightbox, pembersihan atau kuota penyimpanan, menghapus data EXIF pada berkas asli, mengubah status pesanan dari foto di chat (pembeli tetap mengunggah bukti di halaman pembayaran).
- **Anti-tujuan (gagal walau secara teknis jalan):** pengguna lain, termasuk pembeli lain dan tamu, bisa membuka foto; alamat `/rails/active_storage/...` muncul di HTML atau siaran; berkas non-gambar (mis. SVG/HTML) tersaji inline; pesan teks biasa jadi rusak; foto muncul ganda di layar pengirim.

## Batasan
- Active Storage sudah dipakai (`:local` di development dan production, `image_processing` + libvips terpasang). Kecepatan: ukuran kecil dibuat sesuai kebutuhan (varian), bukan saat siaran.
- Penyimpanan berupa disk server dan akan bertambah; `rate_limit` yang ada (10 pesan/menit) membatasi laju unggah pembeli.
- Teks untuk pengguna berbahasa Indonesia, komentar kode berbahasa Indonesia.
- Fixture global dimatikan: tes membuat datanya sendiri. Berkas uji dibuat di dalam tes (bukan fixture).

## Diserahkan ke pembuat (rencana)
Nama rute dan controller; bentuk tepat varian ukuran kecil; cara menyajikan berkas (kirim isi langsung atau alihkan ke alamat bertanda tangan berumur pendek, selama aturan di atas terpenuhi); urutan callback agar foto sudah terlampir saat siaran dibuat; pesan error dan teks tombol.

## Pengujian (arah)
Model: format dan ukuran diterima/ditolak, pesan hanya-foto sah, tanpa teks dan foto ditolak. Controller foto: pemilik 200, admin 200, pembeli lain 404, tamu → login, tipe isi benar. Halaman dan siaran tidak memuat `/rails/active_storage`. Pesan dengan foto lewat `create` pembeli dan admin (HTML dan Turbo). Uji manual dua jendela.
