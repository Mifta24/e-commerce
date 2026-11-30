# Chat Pembeli–Penjual (Tahap 1) — Rencana Belajar & Implementasi

> **Untuk pelaksana:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans. Rencana ini ditulis sebagai panduan belajar: **pemilik proyek yang mengetik kodenya sendiri**, Claude menjelaskan dan membantu kalau macet. Langkah memakai checkbox (`- [ ]`).

**Tujuan:** Pembeli dan admin bertukar pesan pribadi tanpa reload: satu percakapan per pembeli, dibuka dari navbar, halaman produk, dan halaman pesanan.

**Arsitektur:** Model `Conversation` (satu per pembeli, indeks unik `user_id`) dan `Message` (pengirim, isi, konteks opsional `Product`/`Order`). Pesan baru disiarkan `Message` sendiri (`after_create_commit`) lewat Turbo Streams di atas Action Cable; halaman berlangganan dengan `turbo_stream_from`. Posisi gelembung ditentukan CSS dari peran pengirim dan `data-viewer` di wadah halaman. Pola controller mengikuti `CommentsController`/`RatingsController`.

**Tech Stack:** Rails 8.1, PostgreSQL, Action Cable + Redis (development), turbo-rails 2.0.23, Stimulus, minitest, Bootstrap + CSS yang sudah ada.

**Spec:** [docs/superpowers/specs/2026-11-30-chat-pembeli-penjual-design.md](../specs/2026-11-30-chat-pembeli-penjual-design.md)

## Global Constraints

- Tabel `conversations`: `user_id` (wajib, FK, indeks **unik**), `last_message_at` (datetime), timestamps. Tabel `messages`: `conversation_id` (wajib, FK), `user_id` (pengirim, wajib, FK), `body` (text, wajib), `context_type`/`context_id` (boleh kosong), `read_at` (datetime, boleh kosong, dibuat sekarang tapi **belum dipakai**), timestamps; indeks `[conversation_id, created_at]`.
- `Message::MAX_BODY = 1000`; isi dipangkas spasi tepinya; kosong atau lebih dari 1000 ditolak.
- Konteks hanya `Product` atau `Order`; `Order` harus milik pembeli pemilik percakapan; **pesan admin tidak membawa konteks**. Konteks dari form dikirim sebagai `product_id`/`order_id` (id), tidak pernah nama kelas, tidak ada `constantize` dari input.
- Pengirim = pembeli pemilik percakapan atau seorang admin.
- Rute pembeli: `resource :conversation, only: :show` dengan `resources :messages, only: :create` di dalamnya (`/conversation`, tanpa id). Rute admin: `namespace :admin { resources :conversations, only: %i[index show] { resources :messages, only: :create } }`.
- `rate_limit to: 10, within: 1.minute, by: -> { current_user.id }` pada `create` pembeli.
- Tampil **50 pesan terakhir**, urutan lama → baru. Isi pesan dirender `simple_format(h(body))`, tidak pernah `raw`/`html_safe`.
- Satu partial untuk semua pelanggan siaran: label pengirim "Toko" untuk pesan admin, nama user untuk pesan pembeli; label produk menaut ke `product_path`, label pesanan teks biasa ("Tentang: Pesanan #12"); konteks yang sudah terhapus tampil "Produk/Pesanan sudah tidak tersedia".
- Cable development: `adapter: redis`, `url` dari `ENV["REDIS_URL"]` dengan default `redis://localhost:6379/1`; test tetap `test`; produksi tidak diubah.
- Teks untuk pengguna berbahasa Indonesia; komentar kode berbahasa Indonesia (gaya proyek). Fixture global dimatikan: tes membuat datanya sendiri di `setup`.

## Review Focus

Hal yang tersirat dari spec tapi mudah terlewat; tiap baris punya tesnya di task yang disebut.

1. Isi pesan berisi `<script>`/HTML tampil sebagai teks, juga pada pesan yang disiarkan (Task 2 dan 4).
2. `order_id` milik user lain, `order_id`/`product_id` yang tidak ada, atau tidak terisi: pesan tetap terkirim tanpa konteks, bukan error 500 (Task 2).
3. Produk yang jadi konteks kemudian dihapus: halaman chat tidak error dan memakai label "tidak tersedia" (Task 2).
4. Pesan kosong, hanya spasi, lebih dari 1000 karakter, atau parameter `message` hilang tidak membuat pesan dan tidak membuat 500 (Task 1 dan 2).
5. Percakapan berisi lebih dari 50 pesan menampilkan 50 terbaru, urutan lama → baru (Task 1).

## Struktur File

| File | Tugas |
|------|-------|
| `db/migrate/*_create_conversations.rb`, `*_create_messages.rb` (baru) | Tabel |
| `app/models/conversation.rb`, `app/models/message.rb` (baru); `app/models/user.rb` (ubah) | Model dan aturan |
| `config/routes.rb` (ubah) | Rute pembeli dan admin |
| `app/controllers/conversations_controller.rb`, `messages_controller.rb` (baru) | Chat sisi pembeli |
| `app/controllers/admin/conversations_controller.rb`, `admin/messages_controller.rb` (baru) | Chat sisi admin |
| `app/views/conversations/show.html.erb`, `app/views/messages/_message.html.erb`, `_form.html.erb`, `_konteks.html.erb`, `app/views/admin/conversations/index.html.erb`, `show.html.erb` (baru) | Tampilan |
| `app/assets/stylesheets/chat.css` (baru) | Gelembung dan posisi |
| `app/javascript/controllers/chat_controller.js` (baru) | Gulir ke bawah, kosongkan form |
| `app/views/shared/_navbar.html.erb`, `app/views/admin/shared/_sidebar.html.erb`, `app/views/products/show.html.erb`, `app/views/orders/show.html.erb` (ubah) | Pintu masuk |
| `config/cable.yml` (ubah) | Redis di development |
| `test/models/conversation_test.rb`, `message_test.rb`, `test/controllers/conversations_controller_test.rb`, `messages_controller_test.rb`, `test/controllers/admin/conversations_controller_test.rb`, `admin/messages_controller_test.rb`, `test/controllers/chat_entry_points_test.rb`, `test/channels/connection_test.rb` (baru) | Tes |

Jalankan tes per file: `bin/rails test <file>`.

---

### Task 1: Tabel dan model `Conversation` + `Message`

**Konsep:** *Migrasi dengan `references`* (termasuk polymorphic), *indeks unik*, *validasi kustom*, dan *`find_or_create_by`* untuk membuat percakapan malas (saat pertama dibutuhkan).

**Files:**
- Create: `db/migrate/<timestamp>_create_conversations.rb`, `db/migrate/<timestamp>_create_messages.rb`, `app/models/conversation.rb`, `app/models/message.rb`, `test/models/conversation_test.rb`, `test/models/message_test.rb`
- Modify: `app/models/user.rb`

**Interfaces:**
- Produces:
  - `Conversation.untuk(user) -> Conversation` (cari atau buat milik `user`); `Conversation::TAMPIL = 50`; `Conversation#pesan_tampil -> Array<Message>` (50 pesan terakhir, lama → baru, `user` dan `context` sudah di-preload).
  - `Message::MAX_BODY = 1000`; `Message::KONTEKS = %w[Product Order]`; `Message#peran -> "admin" | "customer"` (dari peran pengirim); `Message.cari_konteks(user, product_id: nil, order_id: nil) -> Product | Order | nil` (produk dicari lewat `Product.find_by`, pesanan hanya lewat `user.orders`; `product_id` didahulukan; tidak ketemu → `nil`).
  - `User has_one :conversation`, `has_many :messages` (keduanya `dependent: :destroy`).

- [ ] **Step 1: Buat cabang dan catat kondisi awal.** `git checkout -b fitur/chat-pembeli-penjual` (dari cabang yang sekarang), jalankan `bin/rails test`, tulis jumlah failure/error sebagai pembanding di Task 4 Step 6 dan Task 5 Step 5.
- [ ] **Step 2: Tulis tes `Conversation` yang gagal** di `test/models/conversation_test.rb`: `"untuk membuat percakapan sekali per user"` (dua kali panggil → `Conversation.count` naik 1, objek sama); `"user kedua tidak bisa punya percakapan kedua"` (`Conversation.create` kedua untuk user sama → `assert_not persisted?`); `"pesan_tampil memberi 50 terakhir, lama ke baru"` (buat 55 pesan dengan `created_at` berurutan; `assert_equal 50, hasil.size`, `assert_equal "pesan 6", hasil.first.body`, `assert_equal "pesan 55", hasil.last.body`).
- [ ] **Step 3: Tulis tes `Message` yang gagal** di `test/models/message_test.rb` (dua `User` biasa, satu admin, satu `Product`; pesanan lewat `buat_pesanan`): sah dari pembeli pemilik; sah dari admin; ditolak dari pembeli lain; ditolak kosong, spasi saja, dan 1001 karakter (1000 sah); `body` dipangkas (`"  halo  "` → `"halo"`); konteks `Product` sah; konteks `Order` milik pembeli sah; konteks `Order` milik user lain ditolak; konteks `User` (`context: user`) ditolak; admin dengan konteks ditolak; `"peran"` mengembalikan `"admin"`/`"customer"`; `cari_konteks`: produk ketemu, `order_id` milik pembeli ketemu, `order_id` milik user lain → `nil`, id tidak ada → `nil`, `product_id` didahulukan; setelah `create`, `conversation.reload.last_message_at` sama dengan `created_at` pesan.
- [ ] **Step 4: Jalankan tes, pastikan gagal** (`bin/rails test test/models/conversation_test.rb test/models/message_test.rb` → `NameError: uninitialized constant Conversation`).
- [ ] **Step 5: Tulis dua migrasi** sesuai Global Constraints (`t.references :user, null: false, foreign_key: true, index: { unique: true }` untuk percakapan; `t.references :context, polymorphic: true` untuk pesan; indeks `[conversation_id, created_at]`), lalu `bin/rails db:migrate`. Periksa `db/schema.rb` berisi kedua tabel dan indeks unik.
- [ ] **Step 6: Implementasikan `Conversation` dan `Message`** (signature di Interfaces). `Message`: `belongs_to :conversation`, `belongs_to :user`, `belongs_to :context, polymorphic: true, optional: true`; `normalizes :body` (pangkas spasi, seperti `Rating`); validasi panjang; `validate :pengirim_sah` dan `validate :konteks_sah` (jenis harus di `KONTEKS`, `Order` harus `conversation.user_id`-nya sama dengan `user_id` pesanan, pesan admin tanpa konteks); `after_create_commit` memperbarui `conversation.last_message_at` (pakai `update_column`). Tambahkan relasi di `User`.
- [ ] **Step 7: Jalankan tes** → hijau.
- [ ] **Step 8: Commit.** `git add -A && git commit -m "feat: model Conversation dan Message"`

---

### Task 2: Chat sisi pembeli (tanpa real-time)

**Konsep:** *Controller bersarang tunggal* (`resource :conversation`), *strong parameters* (`params.expect`), kenapa konteks dikirim sebagai **id** (bukan nama kelas), dan *partial* yang dipakai ulang oleh siaran di Task 4.

**Files:**
- Create: `app/controllers/conversations_controller.rb`, `app/controllers/messages_controller.rb`, `app/views/conversations/show.html.erb`, `app/views/messages/_message.html.erb`, `_form.html.erb`, `_konteks.html.erb`, `app/assets/stylesheets/chat.css`, `test/controllers/conversations_controller_test.rb`, `test/controllers/messages_controller_test.rb`
- Modify: `config/routes.rb`

**Interfaces:**
- Consumes: Task 1 (`Conversation.untuk`, `#pesan_tampil`, `Message.cari_konteks`, `Message#peran`, `Message::MAX_BODY`).
- Produces: helper rute `conversation_path`, `conversation_messages_path`; partial `messages/_message` (local `message`; wadah gelembung `id: dom_id(message)`, kelas `bubble bubble-#{message.peran}`, label pengirim, label konteks, isi); partial `messages/_konteks` (local `message`); partial `messages/_form` (locals `url:`, `konteks:` yaitu `Product`/`Order`/`nil`; kolom `message[body]` dan, bila ada konteks, field tersembunyi `product_id` atau `order_id` di luar `message[]`); daftar pesan berada di elemen `#messages`; wadah halaman memakai `data-viewer="customer"`.

- [ ] **Step 1: Tulis tes `ConversationsController` yang gagal:** tamu → redirect `new_session_path`; pembeli login → 200 dan `Conversation` miliknya terbentuk; hanya pesan percakapan sendiri yang tampil (pesan pembeli lain tidak ada di `response.body`); `<script>alert(1)</script>` di body tampil ter-escape (`assert_select "script", false` dan teks `&lt;script&gt;` ada); `?product_id=` valid → `assert_select ".chat-konteks", text: /Tentang: .+/` dan field `input[name=product_id]`; `?order_id=` milik user lain → tidak ada `.chat-konteks`; konteks produk yang sudah dihapus pada pesan lama → 200 dan teks "tidak tersedia" tampil (hapus produk yang tak punya pesanan).
- [ ] **Step 2: Tulis tes `MessagesController` yang gagal:** tamu → redirect login dan `Message.count` tetap; kirim `message[body]` → `Message` terbentuk dengan `user` = pembeli dan `conversation` = miliknya, redirect `conversation_path`; kirim `message[user_id]`/`message[conversation_id]` milik orang lain → diabaikan (pesan tetap atas nama pembeli dan percakapan miliknya); `product_id` valid → `context == produk`; `order_id` milik user lain → pesan tersimpan, `context` `nil`; `product_id` tidak ada → pesan tersimpan, `context` `nil`; body kosong → tidak ada `Message` baru, redirect dengan `flash[:alert]`; body 1001 karakter → sama; tanpa param `message` sama sekali → respons 400 (bukan 500). Catatan: `rate_limit` tidak diuji otomatis karena `cache_store` test adalah `:null_store`; diperiksa manual di Task 5.
- [ ] **Step 3: Jalankan tes, pastikan gagal** (`NoMethodError`/routing error).
- [ ] **Step 4: Tambahkan rute** pembeli di `config/routes.rb` (Global Constraints).
- [ ] **Step 5: Implementasikan `ConversationsController#show`** (`@conversation = Conversation.untuk(current_user)`, `@pesan = @conversation.pesan_tampil`, `@konteks = Message.cari_konteks(current_user, product_id: params[:product_id], order_id: params[:order_id])`) dan **`MessagesController#create`**: `params.expect(message: [:body])`; konteks dari `Message.cari_konteks`; berhasil → `redirect_to conversation_path`; gagal → redirect dengan `alert: pesan.errors.full_messages.to_sentence`. `rate_limit` seperti `CommentsController` dengan `with:` redirect ke `conversation_path` dan alert "Terlalu banyak pesan. Coba lagi sebentar.".
- [ ] **Step 6: Buat tampilan dan CSS.** `show`: judul "Chat dengan toko", wadah `<div class="chat" data-viewer="customer">`, daftar `#messages` berisi `render @pesan`, chip `.chat-konteks` ("Tentang: …", dengan tautan "tanpa konteks" ke `conversation_path`) bila `@konteks`, lalu `_form`. `chat.css`: `.bubble-customer` rata kanan dan `.bubble-admin` rata kiri bila `[data-viewer=customer]`, kebalikannya bila `[data-viewer=admin]`; `#messages` bisa digulir dengan tinggi maksimal (Bootstrap + variabel yang ada).
- [ ] **Step 7: Jalankan tes** → hijau. Lalu buka `/conversation?product_id=<id>` di browser dan kirim satu pesan untuk melihat bentuknya.
- [ ] **Step 8: Commit.** `git add -A && git commit -m "feat: halaman chat pembeli"`

---

### Task 3: Chat sisi admin (inbox + percakapan) dan pengalihan admin

**Konsep:** *Namespace admin yang mewarisi `Admin::BaseController`* (pengaman otomatis), dan kenapa admin **tidak** memakai `/conversation` milik pembeli.

**Files:**
- Create: `app/controllers/admin/conversations_controller.rb`, `app/controllers/admin/messages_controller.rb`, `app/views/admin/conversations/index.html.erb`, `show.html.erb`, `test/controllers/admin/conversations_controller_test.rb`, `test/controllers/admin/messages_controller_test.rb`
- Modify: `config/routes.rb`, `app/controllers/conversations_controller.rb`, `app/views/admin/shared/_sidebar.html.erb`

**Interfaces:**
- Consumes: Task 2 (`messages/_message`, `messages/_form`, chat.css, `#messages`).
- Produces: `admin_conversations_path`, `admin_conversation_path(c)`, `admin_conversation_messages_path(c)`; wadah halaman admin memakai `data-viewer="admin"`.

- [ ] **Step 1: Tulis tes yang gagal.** Admin: `index` mendaftar hanya percakapan yang punya pesan (percakapan kosong tidak tampil), urut `last_message_at` terbaru dulu, tiap baris menaut ke `admin_conversation_path`; `show` menampilkan pesan pembeli itu dan nama + email pembeli, serta tautan ke `admin_customer_path(pembeli)` (halaman pelanggan sudah memuat daftar pesanan dengan tautan `admin_order_path`); `create` membuat `Message` dengan `user` = admin, `conversation` = yang dituju, `context` `nil` (bahkan bila `product_id` dikirim), body kosong ditolak; pembeli biasa → redirect `root_path` untuk `index`, `show`, dan `create` (tidak ada `Message` baru); tamu → redirect login; admin membuka `/conversation` → redirect `admin_conversations_path`.
- [ ] **Step 2: Jalankan tes, pastikan gagal.**
- [ ] **Step 3: Tambahkan rute admin** dan item sidebar "Chat" (`admin_nav_link "Chat", "chat-left-text", admin_conversations_path, aktif: controller_path.start_with?("admin/conversations")`).
- [ ] **Step 4: Implementasikan** `Admin::ConversationsController#index` (`Conversation.where.not(last_message_at: nil).includes(:user).order(last_message_at: :desc)`) dan `#show` (`Conversation.find`, `pesan_tampil`), `Admin::MessagesController#create` (hanya `message[body]`, tanpa konteks; berhasil/gagal redirect ke `admin_conversation_path` dengan notice/alert), dan pengalihan admin di awal `ConversationsController#show`. Tampilan admin memakai `messages/_message` dan `_form` (`url: admin_conversation_messages_path(@conversation)`, `konteks: nil`).
- [ ] **Step 5: Jalankan tes** → hijau.
- [ ] **Step 6: Commit.** `git add -A && git commit -m "feat: inbox dan chat admin"`

---

### Task 4: Real-time (Redis + Turbo Streams + Stimulus)

**Konsep:** *Action Cable* (koneksi, stream, pelanggan), *signed stream name* (kenapa pembeli lain tidak bisa berlangganan), *Turbo Streams broadcast* dari model, dan *Stimulus* untuk perilaku kecil di browser.

**Files:**
- Create: `app/javascript/controllers/chat_controller.js`, `test/channels/connection_test.rb`
- Modify: `config/cable.yml`, `app/models/message.rb`, `app/controllers/messages_controller.rb`, `app/controllers/admin/messages_controller.rb`, `app/views/conversations/show.html.erb`, `app/views/admin/conversations/show.html.erb`, `app/views/messages/_form.html.erb`, `test/test_helper.rb` (sertakan `Turbo::Broadcastable::TestHelper` di `ActionCable::TestCase`/integration bila belum), `test/models/message_test.rb`, `test/controllers/messages_controller_test.rb`, `test/controllers/conversations_controller_test.rb`

**Interfaces:**
- Consumes: Task 2 dan 3 (partial, `#messages`, `data-viewer`).
- Produces: `Message` menyiarkan dirinya ke stream `conversation` dengan `broadcast_append_to conversation` (target default `messages`, partial default `messages/_message`); `create` (pembeli dan admin) menjawab `turbo_stream` dengan mengosongkan form (berhasil) atau menampilkan error (gagal, status 422), dan **tidak** me-render pesannya; fallback HTML tetap redirect seperti Task 2/3; Stimulus controller `chat` (pasang di wadah `.chat`): target `daftar` (`#messages`) dan `form`; menggulir `daftar` ke paling bawah saat `connect` dan setiap anak baru masuk (`MutationObserver`); `reset()` mengosongkan textarea dan memfokuskannya, dipanggil dari `turbo:submit-end` bila sukses.

- [ ] **Step 1: Tulis tes yang gagal.**
  - `message_test`: `assert_turbo_stream_broadcasts conversation, count: 1` setelah `Message.create!`; pesan di percakapan lain tidak menambah siaran ke stream percakapan ini; siaran memuat teks `<script>` ter-escape (`&lt;script&gt;`).
  - `messages_controller_test`: respons `create` dengan `as: :turbo_stream` bermedia `text/vnd.turbo-stream.html`, **tidak** memuat isi pesan (anti ganda); gagal → status 422; tanpa `turbo_stream` tetap redirect.
  - `conversations_controller_test`: halaman pembeli A memuat `turbo-cable-stream-source` dengan `signed-stream-name` = `Turbo::StreamsChannel.signed_stream_name(conversation_a)`, dan **tidak** memuat nama stream percakapan B; hal yang sama untuk admin pada `admin_conversation_path`.
  - `test/channels/connection_test.rb` (`ApplicationCable::ConnectionTest`): `assert_reject_connection { connect }` tanpa cookie sesi.
- [ ] **Step 2: Jalankan tes, pastikan gagal.**
- [ ] **Step 3: Ubah `config/cable.yml` bagian development** (Global Constraints), tambahkan `channel_prefix` khusus aplikasi. Verifikasi: `bin/rails runner 'puts ActionCable.server.config.cable["adapter"]'` mencetak `redis`; `docker exec redis-dev redis-cli ping` mencetak `PONG`.
- [ ] **Step 4: Tambahkan siaran** `after_create_commit { broadcast_append_to conversation }` di `Message` (digabung dengan pembaruan `last_message_at` yang sudah ada bila lebih rapi).
- [ ] **Step 5: Ubah kedua `create`** (`respond_to` dengan format `turbo_stream` dan `html`); tambahkan `turbo_stream_from @conversation` di kedua halaman chat; pasang `data-controller="chat"` dan target/aksi (`turbo:submit-end->chat#reset`) di wadah dan form; tulis `chat_controller.js`. Controller baru terdaftar otomatis lewat `pin_all_from` di `config/importmap.rb` (tidak perlu pin baru).
- [ ] **Step 6: Jalankan seluruh tes** (`bin/rails test`) → hijau; failure/error tidak lebih banyak dari catatan di Task 1 Step 1.
- [ ] **Step 7: Uji manual dua arah.** Jalankan `bin/dev` (atau `bin/rails server`), buka jendela biasa sebagai pembeli di `/conversation` dan jendela incognito sebagai admin di `/admin/conversations/<id>`. Kirim pesan dari kedua sisi: pesan muncul di sisi lain tanpa reload, di sisi pengirim muncul **sekali**, gelembung pembeli dan admin berseberangan di kedua layar, textarea kosong setelah kirim, daftar tergulir ke bawah. Saat kedua halaman terbuka, `docker exec redis-dev redis-cli pubsub channels` menampilkan channel milik aplikasi. Kirim 11 pesan dalam semenit dari pembeli: pesan ke-11 ditolak dengan alert "Terlalu banyak pesan…" (uji `rate_limit`).
- [ ] **Step 8: Commit.** `git add -A && git commit -m "feat: chat real-time dengan Turbo Streams dan Redis"`

---

### Task 5: Pintu masuk (navbar, halaman produk, halaman pesanan) dan pemeriksaan akhir

**Konsep:** *Memakai ulang satu tujuan dari beberapa tempat* lewat parameter URL, dan pemeriksaan keamanan statis (`brakeman`).

**Files:**
- Create: `test/controllers/chat_entry_points_test.rb`
- Modify: `app/views/shared/_navbar.html.erb`, `app/views/products/show.html.erb`, `app/views/orders/show.html.erb`

**Interfaces:**
- Consumes: `conversation_path(product_id:)`, `conversation_path(order_id:)`, `admin_conversations_path`.

- [ ] **Step 1: Tulis tes yang gagal** di `chat_entry_points_test.rb`: halaman produk (pembeli login) memuat tautan ke `conversation_path(product_id: produk.id)` berteks "Tanya penjual"; tamu yang membuka halaman produk juga melihat tautan itu, dan mengikutinya mengalihkan ke `new_session_path`; halaman pesanan milik pembeli memuat tautan ke `conversation_path(order_id: pesanan.id)` berteks "Tanya soal pesanan ini"; navbar pembeli menaut ke `conversation_path`, navbar admin menaut ke `admin_conversations_path`.
- [ ] **Step 2: Jalankan tes, pastikan gagal.**
- [ ] **Step 3: Tambahkan tautan.** Navbar: ikon `bi-chat-dots` dengan `title: "Chat"` di blok `nav-icons`, tujuan bergantung `admin?`. Halaman produk: tombol "Tanya penjual" di dekat bagian favorit. Halaman pesanan: tombol "Tanya soal pesanan ini" (letak bebas, mis. di atas `orders/payment`).
- [ ] **Step 4: Jalankan tes** → hijau.
- [ ] **Step 5: Pemeriksaan akhir.** `bin/rails test` (angka sama atau lebih baik dari Task 1 Step 1), `bin/rubocop`, `bin/brakeman -q` tanpa temuan baru di file chat.
- [ ] **Step 6: Commit.** `git add -A && git commit -m "feat: pintu masuk chat dari navbar, produk, dan pesanan"`
