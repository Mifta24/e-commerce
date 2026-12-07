# Lampiran Foto pada Chat — Rencana Belajar & Implementasi

> **Untuk pelaksana:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans. Rencana ini ditulis sebagai panduan belajar: **pemilik proyek yang mengetik kode**, pelaksana menulis tes, menjelaskan tiap langkah sebagai mentor, memeriksa hasil, dan menunjuk kesalahan agar pemilik memperbaikinya sendiri. Langkah memakai kotak centang (`- [ ]`).

**Tujuan:** Pembeli dan admin dapat melampirkan satu foto pada pesan chat, yang hanya bisa dibuka oleh peserta percakapan itu.

**Arsitektur:** `Message` mendapat `has_one_attached :photo` dengan validasi tipe dan ukuran. Foto tidak pernah memakai alamat bawaan Active Storage: sebuah controller (`MessagePhotosController#show`) mengecek hak akses lalu mengirim isi berkas. Gelembung (satu partial untuk pembeli, admin, dan siaran) hanya memuat alamat rute buatan sendiri itu.

**Tech Stack:** Rails 8.1, Active Storage (`:local`), `image_processing` + libvips (sudah terpasang), turbo-rails 2.0.23, minitest.

**Spec:** [docs/superpowers/specs/2026-12-07-lampiran-chat-design.md](../specs/2026-12-07-lampiran-chat-design.md) (melanjutkan [chat tahap 1](../specs/2026-11-30-chat-pembeli-penjual-design.md) yang sudah di `main`).

## Global Constraints

- Satu foto per pesan; tipe isi **`image/jpeg`, `image/png`, `image/webp`**; **maksimal 5 MB** (`5.megabytes`, diperiksa dari `content_type` dan `byte_size` seperti `Payment#proof_must_be_valid`). Tidak ada SVG, GIF, PDF.
- Pesan sah bila **ada teks atau ada foto**. Tanpa keduanya: ditolak dengan alasan **"Pesan atau foto harus diisi"**. Batas teks 1000 karakter tetap berlaku (juga bila ada foto). Teks biasa tanpa foto bekerja persis seperti sekarang.
- Pembeli **dan** admin boleh mengirim foto.
- Hanya peserta yang boleh membuka foto: **admin** (semua pesan) atau **pembeli pemilik percakapan** (pesan percakapannya). Di luar itu **404** (bukan 403); tamu → `new_session_path`.
- Penyajian: satu rute `show`; dua ukuran, kecil (`?ukuran=kecil`, varian `:small` = `resize_to_limit: [320, 320]`) untuk gelembung dan asli (tanpa parameter) saat diklik, dibuka di tab baru. Respons memakai `disposition: "inline"`, tipe isi dari berkas yang sudah divalidasi, `X-Content-Type-Options: nosniff`, dan `Cache-Control` berisi `private`.
- **Tidak ada `url_for(photo)`, `rails_blob_path`, atau alamat `/rails/active_storage/...` di tampilan, respons Turbo, maupun siaran.** Gelembung hanya memakai `message_photo_path`.
- Siaran dan respons Turbo tidak berubah bentuk: pesan berfoto memakai partial `messages/_message` yang sama.
- Teks untuk pengguna berbahasa Indonesia; komentar kode berbahasa Indonesia. Fixture global dimatikan: tes membuat datanya sendiri; berkas uji dibuat di dalam tes.

## Review Focus

Hal yang tersirat dari spec tapi mudah terlewat; tiap baris punya tesnya di task yang disebut.

1. Berkas yang bukan gambar sungguhan: SVG, GIF, atau teks bernama `.png` tidak membuat 500 dan tidak pernah tersaji sebagai HTML/SVG (Task 1 dan 2).
2. Pesan dengan foto tetapi teks kosong atau hanya spasi sah; tanpa foto dan tanpa teks ditolak dengan alasan; teks lebih dari 1000 karakter tetap ditolak walau ada foto (Task 1).
3. Foto lebih dari 5 MB ditolak: pesan tidak terbentuk, Turbo menjawab 422 dengan alasan, ketikan tidak hilang (Task 1 dan 3).
4. Meminta foto dengan id pesan yang tidak ada, pesan tanpa foto, atau milik pembeli lain: 404 (bukan 500); tamu diarahkan ke login (Task 2).
5. `/rails/active_storage` tidak muncul di halaman chat, respons `create`, maupun isi siaran (Task 3).

## Struktur File

| File | Tugas |
|------|-------|
| `app/models/message.rb` (ubah) | `has_one_attached :photo`, varian `:small`, validasi foto, teks boleh kosong bila ada foto |
| `test/test_helpers/photo_test_helper.rb` (baru), `test/test_helper.rb` (ubah) | PNG kecil dan pembuat berkas unggahan untuk tes |
| `config/routes.rb` (ubah), `app/controllers/message_photos_controller.rb` (baru) | Penyaji foto dengan pemeriksaan akses |
| `app/controllers/messages_controller.rb`, `app/controllers/admin/messages_controller.rb` (ubah) | Menerima `message[photo]` |
| `app/views/messages/_form.html.erb`, `_message.html.erb` (ubah), `app/assets/stylesheets/chat.css` (ubah) | Pilih foto dan tampilkan di gelembung |
| `test/models/message_test.rb`, `test/controllers/message_photos_controller_test.rb` (baru), `messages_controller_test.rb`, `admin/messages_controller_test.rb`, `conversations_controller_test.rb` (ubah) | Tes |

Jalankan tes per file: `bin/rails test <file>`. Cabang kerja: `fitur/lampiran-chat` (sudah dibuat dari `main`).

---

### Task 1: Foto pada `Message` (model dan validasi)

**Konsep:** *Active Storage* (`has_one_attached`, `blob`, `content_type`, `byte_size`), *varian* gambar, dan kenapa tipe isi dicek di server walau form sudah memakai `accept`.

**Files:**
- Create: `test/test_helpers/photo_test_helper.rb`
- Modify: `app/models/message.rb`, `test/test_helper.rb` (sertakan `PhotoTestHelper` di `ActiveSupport::TestCase`), `test/models/message_test.rb`

**Interfaces:**
- Produces: `Message::PHOTO_TYPES = %w[image/jpeg image/png image/webp]`, `Message::MAX_PHOTO = 5.megabytes`; `Message#photo` (attachment, varian `:small`); teks `body` boleh `""` bila ada foto (nilai `nil` dinormalkan menjadi `""`, karena kolom `body` `NOT NULL`).
- Helper tes `PhotoTestHelper`: konstanta `SMALL_PNG` (Base64 PNG 1x1 yang sama dengan `return_requests_controller_test.rb`), `uploaded_photo(isi: SMALL_PNG, tipe: "image/png", nama: "bukti.png") -> Rack::Test::UploadedFile`, dan `create_photo_message(percakapan:, user:, body: "", **foto) -> Message` (membuat pesan dengan `photo: uploaded_photo(**foto)`).

- [ ] **Step 1: Tulis tes yang gagal** di `message_test.rb` (memakai `pesan(...)` dan `@percakapan` yang sudah ada; `photo:` ditambahkan ke helper `pesan` sebagai argumen):
  - pesan hanya-foto (`body: ""`) sah; foto + teks sah; `body: nil` dengan foto tersimpan sebagai `""`.
  - `body: "   "` tanpa foto tidak sah dan `errors.full_messages` memuat `"Pesan atau foto harus diisi"`; teks biasa tanpa foto tetap sah.
  - foto + teks 1001 karakter tidak sah (`"Pesan maksimal 1000 karakter"`).
  - `image/gif` dan `image/svg+xml` (dilampirkan dengan `identify: false`) tidak sah dengan alasan `"Foto harus berformat JPG, PNG, atau WebP"`; `image/jpeg` dan `image/webp` sah.
  - foto `5.megabytes + 1` byte tidak sah (`"Foto maksimal 5 MB"`); tepat `5.megabytes` sah.
  - `message.photo.variant(:small).processed` untuk PNG sungguhan menghasilkan berkas gambar (`.download` tidak kosong).
- [ ] **Step 2: Jalankan tes, pastikan gagal** (`NoMethodError: photo`). Expected: tes foto gagal, tes lama tetap hijau.
- [ ] **Step 3: Tulis `PhotoTestHelper` dan sertakan di `test_helper.rb`.**
- [ ] **Step 4: Ubah `Message`:** `has_one_attached :photo do |a| a.variant :small, resize_to_limit: [ 320, 320 ] end` (deklarasikan **di atas** callback `after_create_commit`); `validates :body` jadi presence hanya `unless: -> { photo.attached? }` dengan pesan `"Pesan atau foto harus diisi"` yang tampil tanpa awalan nama kolom (gunakan `errors.add(:base, ...)` lewat satu `validate`, bukan `presence` dengan `message:`); `validate :foto_sah` meniru `Payment#proof_must_be_valid` dengan `PHOTO_TYPES`/`MAX_PHOTO` dan pesan di atas; `normalizes :body` tetap menangani `\r\n` dan strip, dan `nil` menjadi `""` (opsi `apply_to_nil: true`).
- [ ] **Step 5: Jalankan** `bin/rails test test/models/message_test.rb test/models/conversation_test.rb` → hijau (tes lama tidak berubah perilakunya; alasan "Pesan tidak boleh kosong" untuk teks kosong tanpa foto **diganti** menjadi "Pesan atau foto harus diisi" — perbarui tes lama dan tes `/Pesan tidak boleh kosong/` di dua file controller).
- [ ] **Step 6: Commit.** `git add -A && git commit -m "feat: foto pada pesan chat (model dan validasi)"`

---

### Task 2: Penyaji foto dengan pemeriksaan akses

**Konsep:** *Otorisasi lewat cakupan* (mencari record hanya di antara yang boleh dilihat, sehingga yang lain otomatis 404), *`send_data`*, header keamanan untuk berkas unggahan pengguna.

**Files:**
- Create: `app/controllers/message_photos_controller.rb`, `test/controllers/message_photos_controller_test.rb`
- Modify: `config/routes.rb`

**Interfaces:**
- Consumes: Task 1 (`Message#photo`, varian `:small`, `create_photo_message`, `uploaded_photo`, `SMALL_PNG`).
- Produces: `GET /message_photos/:id` dengan helper `message_photo_path(message, ukuran: "kecil")`; `MessagePhotosController#show`.

- [ ] **Step 1: Tulis tes yang gagal** di `message_photos_controller_test.rb` (setup: admin, `@budi` dengan percakapannya dan pesan berfoto `@pesan`, `@sari` pembeli lain):
  - pemilik: `get message_photo_path(@pesan)` → 200, `response.media_type == "image/png"`, `response.body == SMALL_PNG`, header `Content-Disposition` diawali `inline`, `X-Content-Type-Options == "nosniff"`, `Cache-Control` memuat `private`.
  - `get message_photo_path(@pesan, ukuran: "kecil")` → 200 dan `response.media_type` diawali `image/`.
  - admin → 200 untuk pesan siapa pun.
  - `@sari` → 404 untuk pesan `@budi` (tidak ada isi berkas di `response.body`); tamu → `new_session_path`.
  - pesan tanpa foto dan id yang tidak ada (`message_photo_path(0)`) → 404.
  - berkas yang bukan gambar tetapi bertipe `image/png` (dibuat dengan `attach(..., identify: false)`, isi `"bukan gambar"`): `ukuran: "kecil"` → 200 (jatuh ke berkas asli), bukan 500.
- [ ] **Step 2: Jalankan tes, pastikan gagal** (`NameError`/routing).
- [ ] **Step 3: Tambahkan rute** `resources :message_photos, only: :show` di `config/routes.rb` (di luar namespace admin).
- [ ] **Step 4: Implementasikan `MessagePhotosController#show`.** Cari pesan hanya dalam cakupan akses: admin → `Message`, lainnya → pesan percakapan `current_user` (tanpa percakapan → tidak ada hasil); `find` agar `RecordNotFound` menjadi 404; pesan tanpa foto juga 404. Ukuran kecil: `photo.variant(:small).processed.download`; bila pengolahan gagal karena berkas rusak, pakai `photo.download` (tentukan kelas error dari kegagalan tes terakhir, jangan `rescue StandardError`). Kirim dengan `send_data`, `type: photo.content_type`, `disposition: "inline"`, `filename: photo.filename.to_s`; `expires_in 1.hour` (default `private`).
- [ ] **Step 5: Jalankan tes** → hijau.
- [ ] **Step 6: Commit.** `git add -A && git commit -m "feat: penyaji foto chat dengan pemeriksaan akses"`

---

### Task 3: Mengirim dan menampilkan foto di chat

**Konsep:** *Unggah berkas lewat form Turbo* (`multipart`, `params.expect` dengan berkas), menampilkan lampiran di partial yang sama untuk dua peran dan siaran, dan memastikan alamat bawaan Active Storage tidak bocor.

**Files:**
- Modify: `app/controllers/messages_controller.rb`, `app/controllers/admin/messages_controller.rb`, `app/views/messages/_form.html.erb`, `app/views/messages/_message.html.erb`, `app/assets/stylesheets/chat.css`, `test/controllers/messages_controller_test.rb`, `test/controllers/admin/messages_controller_test.rb`, `test/controllers/conversations_controller_test.rb`, `test/models/message_test.rb`

**Interfaces:**
- Consumes: Task 1 (`photo`, validasi), Task 2 (`message_photo_path(message, ukuran: "kecil")`).
- Produces: `message[photo]` diterima kedua `create`; gelembung berfoto: `<a href=message_photo_path target=_blank rel=noopener><img class="bubble-photo" src=message_photo_path(ukuran: "kecil") alt=... loading=lazy></a>`; teks `<p>` hanya dirender bila `body` ada isi.

- [ ] **Step 1: Tulis tes yang gagal.**
  - `messages_controller_test`: kirim `message[photo]` + teks → `Message.last.photo.attached?`, redirect `conversation_path`; foto saja tanpa teks → tersimpan; `as: :turbo_stream` dengan foto → 200, `assert_turbo_stream action: "append", target: "messages"` dan isi respons memuat `message_photo_path(Message.last, ukuran: "kecil")`; foto `image/gif` → tidak ada pesan baru, 422, `chat-error` berisi `"Foto harus berformat"`; foto di atas 5 MB → 422 `"Foto maksimal 5 MB"`; tanpa teks dan tanpa foto → 422 `"Pesan atau foto harus diisi"`; `message[photo]` yang dikirim bersama `product_id` tetap membawa konteks.
  - `admin/messages_controller_test`: admin mengirim foto → pesan berfoto di percakapan yang dituju; foto GIF ditolak dengan 422 (Turbo); pembeli biasa lewat rute admin tetap ke `root_path` (tidak ada pesan).
  - `conversations_controller_test`: halaman pembeli dengan pesan berfoto memuat `img.bubble-photo[src=?]` berisi `message_photo_path(pesan, ukuran: "kecil")` dan tautan `a[target=_blank][href=?]` ke `message_photo_path(pesan)`; `response.body` **tidak** memuat `rails/active_storage`; form memuat `enctype="multipart/form-data"`, `input[type=file][name="message[photo]"][accept*="image/png"]`, dan textarea tanpa atribut `required`; pesan tanpa teks tidak menghasilkan `<p></p>` kosong. Hal yang sama untuk halaman admin (`admin_conversation_path`).
  - `message_test`: `capture_turbo_stream_broadcasts(@percakapan) { create_photo_message(...) }` → HTML siaran memuat `message_photo_path(pesan, ukuran: "kecil")` dan **tidak** memuat `rails/active_storage`.
- [ ] **Step 2: Jalankan tes, pastikan gagal.**
- [ ] **Step 3: Ubah kedua controller `create`:** `params.expect(message: [ :body, :photo ])` dan teruskan `photo: atribut[:photo]` ke `messages.new`; bentuk respons tidak berubah.
- [ ] **Step 4: Ubah `_form.html.erb`:** tambahkan `form.file_field :photo, accept: "image/jpeg,image/png,image/webp"` dengan label "Foto (opsional, JPG/PNG/WebP, maks. 5 MB)"; buang `required: true` pada textarea. Letakkan file di bawah textarea; Stimulus `reset` sudah mengosongkannya (`form.reset()`).
- [ ] **Step 5: Ubah `_message.html.erb`** dan `chat.css`: tampilkan foto di atas teks bila `message.photo.attached?` (struktur di Interfaces; `alt` berisi nama pengirim); teks hanya bila `message.body.present?`. `.bubble-photo { display: block; max-width: 100%; max-height: 240px; border-radius: .5rem; }`.
- [ ] **Step 6: Jalankan tes** → hijau, lalu `bin/rails test` dan bandingkan dengan `main`: kegagalan/error tidak lebih banyak (di `main` saat ini 11 failures, 36 errors).
- [ ] **Step 7: Uji manual dua arah.** `bin/dev`; jendela pembeli di `/conversation`, jendela incognito admin. Kirim foto dari pembeli: muncul di kedua layar tanpa reload dan **sekali** di sisi pengirim; klik foto → tab baru berisi ukuran asli; form dan pilihan file kosong setelah kirim. Admin membalas dengan foto. Lihat sumber halaman (`Ctrl+U`): tidak ada `rails/active_storage`. Salin alamat foto `/message_photos/<id>` ke jendela lain yang login sebagai pembeli **lain**: harus 404; saat logout: halaman login. Coba kirim file `.gif` dan file lebih dari 5 MB: ketikan tetap ada dan alasan tampil.
- [ ] **Step 8: Pemeriksaan akhir.** `bin/rubocop` pada file yang diubah, `bundle exec brakeman -q --no-pager` (tidak ada temuan baru di file chat), lalu commit. `git add -A && git commit -m "feat: kirim dan tampilkan foto di chat"`
