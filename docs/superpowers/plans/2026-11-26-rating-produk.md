# Rating Produk dari Pembeli — Rencana Belajar & Implementasi

> **Untuk pelaksana:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans. Rencana ini ditulis sebagai panduan belajar: **pemilik proyek yang mengetik kodenya sendiri**, Claude menjelaskan dan membantu kalau macet. Langkah memakai checkbox (`- [ ]`).

**Tujuan:** Halaman produk menampilkan rata-rata bintang dan jumlah rating, dan hanya user yang punya pesanan `completed` berisi produk itu yang bisa memberi atau mengubah rating (1–5).

**Arsitektur:** Model `Rating` (user, product, stars) dengan indeks unik `[user_id, product_id]`. Aturan "sudah membeli" ada di satu method, `User#sudah_membeli?(product)`, yang dipakai validasi model dan tampilan. Rata-rata dihitung saat halaman dibuka. Pola mengikuti `Favorite` (model kecil) dan `CommentsController` (redirect dengan notice/alert, `rate_limit`).

**Tech Stack:** Rails 8.1, PostgreSQL, minitest, Bootstrap + `theme.css` yang sudah ada.

**Spec:** [docs/superpowers/specs/2026-11-26-product-ratings-design.md](../specs/2026-11-26-product-ratings-design.md)

## Global Constraints

- Tabel/model `ratings`/`Rating`; kolom `user_id`, `product_id` (wajib), `stars` (integer, wajib). Indeks unik `[user_id, product_id]`.
- `stars` bilangan bulat **1–5**. Satu rating per user per produk.
- Boleh memberi rating hanya bila user punya `Order` berstatus **`completed`** yang berisi produk itu. Status lain (`pending`, `paid`, `shipped`, `canceled`) tidak cukup.
- Server yang menolak (validasi model), bukan hanya form yang disembunyikan.
- User boleh mengubah rating; tidak ada hapus. Tahap 1 tanpa teks ulasan, label "Verified", atau kolom cache rata-rata (teks ulasan masuk di "Tahap 2" di bagian bawah).
- Rute tunggal: `resources :products do resource :rating, only: %i[create update] end`. Wajib login.
- Teks untuk pengguna berbahasa Indonesia; komentar kode berbahasa Indonesia (gaya proyek).

## Review Focus

Hal yang tersirat dari spec tapi mudah terlewat; tiap baris punya tesnya di task yang disebut.

1. Pesanan `completed` yang berisi produk **lain** tidak membuka rating produk ini (Task 1).
2. Pesanan `completed` milik **user lain** berisi produk ini tidak membuka rating untuk user ini (Task 1).
3. `stars` bernilai `"4.5"`, `"abc"`, `0`, `6`, atau kosong ditolak dan tidak ada rating tersimpan (Task 2 dan 3).
4. Kiriman kedua dari user yang sudah punya rating tidak membuat baris kedua; user tidak bisa mengubah rating milik orang lain (Task 3).
5. Produk tanpa rating menampilkan "Belum ada rating", bukan error atau "NaN" (Task 4).

## Struktur File

| File | Tugas |
|------|-------|
| `test/test_helpers/pesanan_test_helper.rb` (baru), `test/test_helper.rb` (ubah) | Helper tes `buat_pesanan` |
| `app/models/user.rb` (ubah) | `sudah_membeli?`, `has_many :ratings` |
| `db/migrate/*_create_ratings.rb`, `app/models/rating.rb` (baru) | Tabel dan model |
| `app/models/product.rb` (ubah) | `has_many :ratings`, `rata_rata_rating`, `jumlah_rating` |
| `config/routes.rb` (ubah), `app/controllers/ratings_controller.rb` (baru) | Simpan dan ubah rating |
| `app/helpers/ratings_helper.rb`, `app/views/ratings/_ringkasan.html.erb`, `_section.html.erb`, `_form.html.erb` (baru) | Tampilan |
| `app/controllers/products_controller.rb`, `app/views/products/show.html.erb` (ubah) | Menyiapkan dan memasang tampilan |
| `test/models/user_test.rb` (ubah), `test/models/rating_test.rb`, `test/controllers/ratings_controller_test.rb`, `test/controllers/product_ratings_test.rb` (baru) | Tes |

Jalankan tes per file: `bin/rails test <file>`. Fixture global sudah dimatikan; tes membuat datanya sendiri di `setup`.

---

### Task 1: Aturan "sudah membeli" di `User`

**Konsep:** *Query dengan join dan `exists?`*, serta kenapa aturan penting diletakkan di satu method yang diuji tersendiri.

**Files:**
- Create: `test/test_helpers/pesanan_test_helper.rb`
- Modify: `test/test_helper.rb`, `app/models/user.rb`, `test/models/user_test.rb`

**Interfaces:**
- Produces: `PesananTestHelper#buat_pesanan(user:, produk:, status: :completed) -> Order` (membuat `Order` dengan semua kolom alamat terisi dan satu `OrderItem` untuk `produk`, tersedia di semua `ActiveSupport::TestCase`); `User#sudah_membeli?(product) -> true/false`.

- [ ] **Step 1: Buat cabang dan catat kondisi awal.** `git checkout -b fitur/rating-produk`, lalu jalankan `bin/rails test` dan tuliskan jumlah failure dan error-nya. Angka ini dipakai sebagai pembanding di Task 4 Step 9.
- [ ] **Step 2: Tulis helper tes** `buat_pesanan` di modul `PesananTestHelper` (`test/test_helpers/pesanan_test_helper.rb`). `Order` mewajibkan `recipient_name`, `phone`, `street`, `city`, `province`, `postal_code`; `OrderItem` mewajibkan `product_name`, `quantity` > 0, `unit_price` >= 0. Sertakan modul itu di `ActiveSupport::TestCase` pada `test/test_helper.rb` (`require_relative` + `include`).
- [ ] **Step 3: Tulis tes yang gagal** di akhir `test/models/user_test.rb`, membuat datanya sendiri (dua `User`, dua `Product`). Nama tes dan asersi:
  - `"sudah_membeli? true untuk pesanan completed berisi produk itu"` → `assert user.sudah_membeli?(produk)`
  - `"sudah_membeli? false untuk status selain completed"` → loop `%i[pending paid shipped canceled]`, tiap status `refute`
  - `"sudah_membeli? false untuk produk lain"` → pesanan completed berisi produk A, `refute user.sudah_membeli?(produk_b)`
  - `"sudah_membeli? false untuk pesanan milik user lain"` → pesanan completed milik user lain, `refute user.sudah_membeli?(produk)`
- [ ] **Step 4: Jalankan, pastikan gagal.** `bin/rails test test/models/user_test.rb` → `NoMethodError: sudah_membeli?`.
- [ ] **Step 5: Implementasikan `User#sudah_membeli?(product)`** di `app/models/user.rb`: `orders.completed.joins(:order_items).exists?(order_items: { product_id: product.id })`.
- [ ] **Step 6: Jalankan lagi** → hijau.
- [ ] **Step 7: Commit.** `git add -A && git commit -m "feat: User#sudah_membeli? dari pesanan completed"`

---

### Task 2: Tabel dan model `Rating`

**Konsep:** *Validasi kustom*, *validasi keunikan dengan scope* (sama dengan `Favorite`), dan *agregasi* (`average`).

**Files:**
- Create: `db/migrate/<timestamp>_create_ratings.rb`, `app/models/rating.rb`, `test/models/rating_test.rb`
- Modify: `app/models/product.rb`, `app/models/user.rb`

**Interfaces:**
- Consumes: `User#sudah_membeli?`, `buat_pesanan` (Task 1).
- Produces: `Rating` (`belongs_to :user`, `:product`; `stars`); `User#ratings`, `Product#ratings`; `Product#rata_rata_rating -> Float | nil` (satu desimal, `nil` bila belum ada rating); `Product#jumlah_rating -> Integer`.

- [ ] **Step 1: Generate model tanpa fixture.** `bin/rails g model Rating user:references product:references stars:integer --no-fixture`
- [ ] **Step 2: Rapikan migrasi.** `stars` menjadi `null: false`, dan tambah `add_index :ratings, [:user_id, :product_id], unique: true` setelah `create_table` (lihat `create_favorites.rb`).
- [ ] **Step 3: Migrasikan.** `bin/rails db:migrate`. Diharapkan `== CreateRatings: migrated` dan `create_table "ratings"` di `db/schema.rb`.
- [ ] **Step 4: Tulis tes yang gagal** di `test/models/rating_test.rb`. `setup` membuat `@user`, `@produk`, dan pesanan completed untuk keduanya; helper `buat(**atribut)` mengembalikan `Rating.new` valid (stars 5). Tes:
  - `"valid untuk pembeli completed"` → `assert buat.valid?`
  - `"stars harus bilangan bulat 1 sampai 5"` → 1 dan 5 valid; `0`, `6`, `nil`, `"4.5"`, `"abc"` tidak valid
  - `"ditolak bila belum membeli"` → user tanpa pesanan: `refute valid?`, `errors[:base]` terisi
  - `"ditolak bila pesanan belum completed"` → pesanan `shipped`: `refute valid?`
  - `"satu rating per user per produk"` → rating pertama disimpan, `buat` kedua `refute valid?`
  - `"rata_rata_rating dan jumlah_rating"` → dua user completed memberi 5 dan 4: `assert_equal 4.5, @produk.rata_rata_rating`, `assert_equal 2, @produk.jumlah_rating`
  - `"rata_rata_rating nil bila belum ada rating"` → `assert_nil @produk.rata_rata_rating`, `assert_equal 0, @produk.jumlah_rating`
- [ ] **Step 5: Jalankan, pastikan gagal.**
- [ ] **Step 6: Isi `Rating`** di `app/models/rating.rb`: `belongs_to :user`, `belongs_to :product`; `validates :stars, numericality: { only_integer: true, in: 1..5 }`; `validates :user_id, uniqueness: { scope: :product_id, message: "sudah memberi rating untuk produk ini" }`; validasi kustom privat `harus_sudah_membeli` yang menambah error pada `:base` ("Rating hanya untuk pembeli yang pesanannya sudah selesai") bila `user` dan `product` ada tetapi `!user.sudah_membeli?(product)`. `numericality` membaca nilai mentah, itulah yang menolak `"4.5"`.
- [ ] **Step 7: Hubungkan.** `has_many :ratings, dependent: :destroy` di `User` dan `Product`; di `Product` tambah `rata_rata_rating` (`ratings.average(:stars)&.round(1)&.to_f`) dan `jumlah_rating` (`ratings.count`).
- [ ] **Step 8: Jalankan lagi** → hijau.
- [ ] **Step 9: Coba di console** (`bin/rails console`): `Rating.new(user:, product:, stars: 5).valid?` lalu `.errors.full_messages` untuk user yang belum membeli. Ini cara tercepat memahami validasi kustom.
- [ ] **Step 10: Commit.** `git add -A && git commit -m "feat: model Rating dengan validasi pembeli completed"`

---

### Task 3: Rute dan `RatingsController`

**Konsep:** *Resource tunggal* (`resource`, bukan `resources`: tidak ada id rating di URL), *scoping lewat `current_user`* supaya tidak bisa menyentuh data orang lain, `params.expect`, dan `rate_limit`.

**Files:**
- Modify: `config/routes.rb`
- Create: `app/controllers/ratings_controller.rb`, `test/controllers/ratings_controller_test.rb`

**Interfaces:**
- Consumes: `Rating`, `User#ratings`, `buat_pesanan`, `sign_in_as`.
- Produces: `POST` dan `PATCH` ke `product_rating_path(product)` dengan parameter `rating[stars]`. Sukses atau gagal selalu redirect ke `product_path(product, anchor: "rating")` dengan `notice` atau `alert`.

- [ ] **Step 1: Tulis tes yang gagal** (`ActionDispatch::IntegrationTest`; `setup` membuat user, produk, pesanan completed). Kirim dengan `post product_rating_url(@produk), params: { rating: { stars: 4 } }`. Tes:
  - `"tamu diarahkan ke login dan tidak membuat rating"` → `assert_redirected_to new_session_url`, `Rating.count` tetap
  - `"pembeli completed membuat rating"` → `assert_difference "Rating.count", 1`, redirect ke `product_url(@produk, anchor: "rating")`, `Rating.last.stars == 4` dan milik `@user`
  - `"user yang belum membeli ditolak server"` → `Rating.count` tetap, `flash[:alert]` terisi
  - `"stars tidak valid ditolak"` → untuk `"0"`, `"6"`, `"4.5"`, `"abc"`, `""`: `Rating.count` tetap, `flash[:alert]` terisi
  - `"kiriman kedua tidak membuat rating baru"` → `post` dua kali, `Rating.count` naik hanya 1, `flash[:alert]` terisi pada kiriman kedua
  - `"pembeli mengubah rating sendiri"` → `patch product_rating_url(@produk), params: { rating: { stars: 2 } }`, `assert_equal 2, @user.ratings.first.stars`
  - `"patch tanpa rating sebelumnya memberi pesan"` → `flash[:alert]` terisi, `Rating.count` nol
  - `"tidak bisa mengubah rating orang lain"` → user kedua (completed) sudah punya rating 5; user pertama `patch` dengan stars 1; rating user kedua tetap 5
- [ ] **Step 2: Jalankan, pastikan gagal** (routing error).
- [ ] **Step 3: Rute.** Di blok `resources :products` pada `config/routes.rb`, tambahkan `resource :rating, only: %i[create update]`. Cek `bin/rails routes -g rating` memuat `POST` dan `PATCH /products/:product_id/rating`.
- [ ] **Step 4: Tulis `RatingsController`** dengan `create` dan `update`. `create`: `produk = Product.find(params[:product_id])`, `rating = current_user.ratings.new(product: produk, stars: nilai)`; `update`: `rating = current_user.ratings.find_by(product: produk)`, bila `nil` redirect dengan alert "Anda belum memberi rating untuk produk ini."; selainnya `rating.update(stars: nilai)`. `nilai` dari `params.expect(rating: [:stars])[:stars]` (nilai mentah, jangan di-`to_i`, supaya `"4.5"` tetap ditolak). Helper privat `ke_rating(produk, **pesan)` meredirect ke `product_path(produk, anchor: "rating")`. Notice "Rating tersimpan." atau alert dari `errors.full_messages.to_sentence`. Tambah `rate_limit to: 10, within: 1.minute, only: %i[create update], by: -> { current_user.id }` (polanya sama dengan `CommentsController`).
- [ ] **Step 5: Jalankan** `bin/rails test test/controllers/ratings_controller_test.rb` → hijau.
- [ ] **Step 6: Commit.** `git add -A && git commit -m "feat: pembeli dapat memberi dan mengubah rating"`

---

### Task 4: Tampilan rating di halaman produk

**Konsep:** *Partial*, *helper view*, *radio button di `form_with`*, dan membaca tampilan dengan `assert_select`.

**Files:**
- Create: `app/helpers/ratings_helper.rb`, `app/views/ratings/_ringkasan.html.erb`, `_section.html.erb`, `_form.html.erb`, `test/controllers/product_ratings_test.rb`
- Modify: `app/controllers/products_controller.rb`, `app/views/products/show.html.erb`

**Interfaces:**
- Consumes: `Product#rata_rata_rating`, `#jumlah_rating`, `User#sudah_membeli?`, `product_rating_path`.
- Produces: `RatingsHelper#bintang(nilai) -> String` (mis. `bintang(4) == "★★★★☆"`, `nil` dianggap 0); di `ProductsController#show`: `@boleh_menilai` (true/false; false untuk tamu) dan `@rating_saya` (`Rating` milik `current_user` untuk produk ini, atau `nil`). `render "ratings/ringkasan", product:` dan `render "ratings/section", product:, boleh_menilai:, rating_saya:`; wadah dengan `id="rating"`.

- [ ] **Step 1: Tulis tes yang gagal** (`ActionDispatch::IntegrationTest`, `get product_url(@produk)`). Tes:
  - `"produk tanpa rating menampilkan Belum ada rating"` → `assert_select` memuat teks itu, status 200
  - `"tamu tidak melihat form rating"` → `assert_select "form[action=?]", product_rating_path(@produk), count: 0`
  - `"user yang belum membeli tidak melihat form, ada keterangan"` → form `count: 0` dan teks "Rating dibuka setelah pesanan selesai"
  - `"pesanan shipped belum membuka form"` → form `count: 0`
  - `"pembeli completed melihat form"` → `assert_select "form[action=?]", product_rating_path(@produk)` dan lima `input[type=radio][name='rating[stars]']`
  - `"rating sendiri terpilih dan rata-rata tampil"` → dua user completed memberi 5 dan 4 (disimpan lewat model); halaman menampilkan "4,5" dan "2 rating"; untuk user pertama, `input[type=radio][value='5'][checked]`
  - Tes helper `bintang`: `bintang(4) == "★★★★☆"`, `bintang(nil) == "☆☆☆☆☆"` (di `test/helpers/ratings_helper_test.rb`, `ActionView::TestCase`).
- [ ] **Step 2: Jalankan, pastikan gagal.**
- [ ] **Step 3: Helper `bintang(nilai)`** di `RatingsHelper`: `nilai.to_i.clamp(0, 5)` jumlah `"★"` diikuti sisanya `"☆"`.
- [ ] **Step 4: Siapkan data di `ProductsController#show`.** `@boleh_menilai = current_user&.sudah_membeli?(@product) || false`, `@rating_saya = current_user&.ratings&.find_by(product: @product)`.
- [ ] **Step 5: Tulis partial.** `_ringkasan`: bila `product.jumlah_rating.zero?` tampilkan "Belum ada rating"; selainnya `bintang(product.rata_rata_rating.round)`, angka dengan koma desimal (`number_with_precision(..., precision: 1, separator: ",")`), dan "N rating". `_section` (`<section id="rating" class="mt-5 pt-4 border-top">`): judul, `_ringkasan`, lalu tiga kemungkinan: `boleh_menilai` → `_form`; user login tapi belum boleh → "Rating dibuka setelah pesanan selesai."; tamu → tautan "Masuk" ke `new_session_path`. `_form`: `form_with model: Rating.new, url: product_rating_path(product), method: (rating_saya ? :patch : :post)` dengan lima radio `form.radio_button :stars, n` (yang sama dengan `rating_saya&.stars` ditandai `checked`), label `bintang(n)`, tombol "Kirim" atau "Ubah". Ikuti gaya `comments/_form.html.erb`.
- [ ] **Step 6: Pasang di `products/show.html.erb`.** `_ringkasan` di kolom kanan tepat di bawah `<h1>`, dan `render "ratings/section", ...` tepat di atas `render "comments/section"`.
- [ ] **Step 7: Jalankan tes** `bin/rails test test/controllers/product_ratings_test.rb test/helpers/ratings_helper_test.rb` → hijau.
- [ ] **Step 8: Cek di browser.** `bin/dev`, masuk sebagai pembeli dengan pesanan `completed`, beri rating lalu ubah. Cek juga sebagai tamu dan sebagai user tanpa pesanan selesai. Lapor ke Claude kalau tampilannya aneh di layar HP.
- [ ] **Step 9: Jalankan seluruh tes** `bin/rails test`. Syarat selesai: tidak ada kegagalan baru dibanding sebelum fitur ini (catat angkanya di awal Task 1 dengan menjalankan `bin/rails test` di cabang baru).
- [ ] **Step 10: Commit.** `git add -A && git commit -m "feat: tampilkan dan isi rating di halaman produk"`

---

# Tahap 2: Teks ulasan

**Spec:** bagian "Tahap 2: Teks ulasan" di [desain](../specs/2026-11-26-product-ratings-design.md).

**Aturan kerja tahap ini (keputusan pemilik):** pemilik yang mengetik dan **yang commit**; tes ditulis di akhir (Task 8). Tiap task diperiksa lewat console/browser, dan Claude boleh menjalankan skrip uji sementara di luar `test/`.

**Constraints tahap 2:** `Rating::MAX_BODY = 1000`; `body` boleh kosong; teks selalu lewat `h()` (dilarang `raw`/`html_safe`); parameter halaman daftar ulasan `ulasan_page` (bukan `reply_page`); rating tanpa teks tidak tampil di daftar tapi tetap masuk rata-rata; nama di daftar tersamar.

**Review Focus tahap 2:**
1. Ulasan berisi `<script>` atau `<b>` tampil sebagai teks biasa (Task 7).
2. Teks tepat 1000 karakter diterima, 1001 ditolak (Task 5).
3. Teks hanya spasi tersimpan `nil` dan tidak muncul di daftar; mengubah ulasan dengan teks kosong menghapus teksnya (Task 5 dan 6).
4. Nama satu-dua huruf atau berspasi di tepi tidak error dan tidak membocorkan nama penuh (Task 7).
5. `?ulasan_page=999` dan `?ulasan_page=abc` tidak error, dan paginasi ulasan tidak mereset halaman komentar (Task 7).

---

### Task 5: Kolom `body` dan validasinya

**Konsep:** *migrasi tambah kolom*, `normalizes` (merapikan nilai sebelum validasi), dan scope.

**Files:**
- Create: `db/migrate/<timestamp>_add_body_to_ratings.rb`
- Modify: `app/models/rating.rb`

**Interfaces:**
- Produces: `ratings.body` (text, boleh kosong); `Rating::MAX_BODY = 1000`; `Rating.bertulis` (scope: rating dengan `body` tidak `nil`).

- [ ] **Step 1: Generate migrasi.** `bin/rails g migration AddBodyToRatings body:text`, lalu `bin/rails db:migrate`. Diharapkan `t.text "body"` (tanpa `null: false`) di `ratings` pada `db/schema.rb`.
- [ ] **Step 2: Isi `Rating`.** Tambahkan konstanta `MAX_BODY = 1000`; `normalizes :body, with: ->(teks) { teks.strip.presence }` (spasi saja menjadi `nil`); `validates :body, length: { maximum: MAX_BODY }`; dan `scope :bertulis, -> { where.not(body: nil) }`.
- [ ] **Step 3: Periksa di console** (`bin/rails console`, database development): `Rating.new(body: "   ").body` harus `nil`; `Rating.new(body: "a" * 1001).tap(&:valid?).errors[:body]` harus berisi pesan "too long"; `"a" * 1000` tidak menghasilkan error pada `:body`.
- [ ] **Step 4: Commit (oleh pemilik).**

---

### Task 6: Form dan controller menerima teks

**Konsep:** *strong parameters* dengan beberapa atribut, dan *prefill* textarea dengan nilai lama.

**Files:**
- Modify: `app/controllers/ratings_controller.rb`, `app/views/ratings/_form.html.erb`

**Interfaces:**
- Consumes: `Rating::MAX_BODY` (Task 5).
- Produces: `RatingsController#atribut_rating` (private; mengembalikan parameter `rating` dengan `stars` dan `body`), menggantikan `nilai_rating`; form mengirim `rating[stars]` dan `rating[body]`.

- [ ] **Step 1: Ganti `nilai_rating` menjadi `atribut_rating`** di controller: `params.expect(rating: %i[stars body])`. `create` memakai `current_user.ratings.new(atribut_rating)` lalu mengisi `product` dengan `@product`; `update` memakai `rating.update(atribut_rating)`. Nilai `stars` tetap mentah (jangan di-`to_i`).
- [ ] **Step 2: Tambah textarea di `_form`** di bawah radio bintang dan di atas tombol: `form.text_area :body, value: rating_saya&.body, rows: 3, maxlength: Rating::MAX_BODY, class: "form-control mb-2", placeholder: "Tulis ulasan (opsional)", "aria-label": "Tulis ulasan"`.
- [ ] **Step 3: Cek di browser.** Sebagai pembeli completed: kirim bintang saja (berhasil), kirim bintang dengan teks (berhasil), buka lagi (textarea terisi teks lama), ubah teks jadi kosong (teks hilang), tempel 1001 karakter lewat inspect element yang melepas `maxlength` (ditolak dengan pesan alert).
- [ ] **Step 4: Commit (oleh pemilik).**

---

### Task 7: Daftar ulasan bertulis

**Konsep:** *scope berantai*, *paginasi dengan nama parameter sendiri*, menyamarkan data pribadi, dan escape teks pengguna.

**Files:**
- Modify: `app/helpers/ratings_helper.rb`, `app/controllers/products_controller.rb`, `app/views/ratings/_section.html.erb`
- Create: `app/views/ratings/_ulasan.html.erb`, `app/views/ratings/_daftar.html.erb`

**Interfaces:**
- Consumes: `Rating.bertulis` (Task 5), `bintang` (Task 4).
- Produces: `RatingsHelper#samarkan_nama(nama) -> String` ("Budi" → "Bu**", "Al" → "A**", " Siti " → "Si**"); di `ProductsController#show`: `@ulasan` (`@product.ratings.bertulis.includes(:user)`, terbaru dulu, `page(params[:ulasan_page]).per(5)`); `render "ratings/daftar", ulasan:` dan `render "ratings/ulasan", rating:`.

- [ ] **Step 1: Helper `samarkan_nama(nama)`.** Potong spasi tepi, ambil dua huruf pertama (satu huruf bila nama hanya satu atau dua huruf), tambahkan `"**"`.
- [ ] **Step 2: Siapkan `@ulasan`** di `ProductsController#show` di bawah `@rating_saya`, dengan urutan `created_at: :desc, id: :desc`.
- [ ] **Step 3: Partial `_ulasan`.** Satu ulasan dalam `<article class="py-3 border-bottom">`: baris kecil dengan `samarkan_nama(rating.user.name)`, `bintang(rating.stars)`, dan tanggal `rating.created_at.strftime("%d-%m-%Y")`; lalu `simple_format(h(rating.body), { class: "mb-0" })`. Ikuti `comments/_comment.html.erb`.
- [ ] **Step 4: Partial `_daftar`.** Jika `ulasan.any?`: judul kecil "Ulasan", `render partial: "ratings/ulasan", collection: ulasan, as: :rating`, dan tautan halaman `paginate ulasan, param_name: :ulasan_page, params: { anchor: "rating" }` (ikuti cara `comments/_section.html.erb` memanggil paginasi; kalau anchor tidak ikut, cek di browser). Jika kosong, tidak menampilkan apa-apa.
- [ ] **Step 5: Pasang di `_section`**, di bawah ringkasan dan di atas form: `render "ratings/daftar", ulasan: ulasan` (tambahkan `ulasan:` ke locals `_section` dan ke pemanggilannya di `products/show.html.erb`).
- [ ] **Step 6: Cek di browser.** Buat beberapa ulasan: satu bintang saja (tidak tampil di daftar, tapi angka rata-rata berubah), satu berisi `<script>alert(1)</script>` (tampil sebagai teks), satu dari user bernama pendek. Buka `?ulasan_page=999` dan `?ulasan_page=abc` (tidak error). Pindah halaman ulasan lalu halaman komentar, dan pastikan masing-masing tidak mereset yang lain.
- [ ] **Step 7: Commit (oleh pemilik).**

---

### Task 8: Tes tahap 1 dan 2

**Konsep:** menulis tes di akhir. Karena tes ditunda, tugas ini mengumpulkan semua yang belum ada supaya tidak ada aturan yang tanpa penjaga.

**Files:**
- Modify: `test/models/user_test.rb`, `test/models/rating_test.rb`
- Create: `test/controllers/ratings_controller_test.rb`, `test/controllers/product_ratings_test.rb`, `test/helpers/ratings_helper_test.rb`

- [ ] **Step 1: `User#sudah_membeli?`** (4 tes, Task 1 Step 3) di `user_test.rb`.
- [ ] **Step 2: `Rating`** (Task 2 Step 4) di `rating_test.rb`, ditambah tes `body`: tepat 1000 valid, 1001 tidak, spasi saja menjadi `nil`, `Rating.bertulis` hanya memuat yang punya teks.
- [ ] **Step 3: Controller** (Task 3 Step 1) di `ratings_controller_test.rb`, ditambah: kirim `rating[body]` tersimpan, mengubah dengan body kosong menjadi `nil`.
- [ ] **Step 4: Tampilan** (Task 4 Step 1) di `product_ratings_test.rb`, ditambah: bintang-saja tidak tampil di daftar, `<script>` tampil ter-escape (`assert_no_match "<script>alert", response.body`), nama tersamar (`assert_match "Bu**", response.body` dan `assert_no_match "Budi", ...` di bagian daftar), `ulasan_page` besar tidak error.
- [ ] **Step 5: Helper** (`bintang` dan `samarkan_nama`) di `ratings_helper_test.rb`: contoh `samarkan_nama("Budi") == "Bu**"`, `samarkan_nama("Al") == "A**"`, `samarkan_nama(" Siti ") == "Si**"`.
- [ ] **Step 6: Jalankan** `bin/rails test`. Syarat selesai: tes baru semua hijau, dan failure/error lama tidak bertambah dari baseline (4 failure, 32 error). Skrip uji sementara Claude di folder scratchpad boleh dijadikan bahan awal.
- [ ] **Step 7: Commit (oleh pemilik).**

---

# Tahap 3: Foto ulasan dan moderasi admin

**Spec:** bagian "Tahap 3: Foto ulasan dan moderasi admin" di [desain](../specs/2026-11-26-product-ratings-design.md).

**Tujuan:** Pembeli bisa melampirkan sampai 3 foto di ulasan, foto tampil sebagai thumbnail di halaman produk, dan admin bisa menyembunyikan/menampilkan ulasan tanpa mengubah rata-rata bintang.

**Arsitektur:** Enum `status` (`visible`/`hidden`) di `ratings` + `has_many_attached :photos` di `Rating`. Moderasi meniru `Comment` + `Admin::CommentsController`; validasi foto meniru `ReturnRequest#photos_must_be_valid`; tampilan foto publik meniru `product.image.variant(:thumb)` (bukan `message_photos`, karena foto ulasan memang publik). `Product#average_rating`/`ratings_total` tidak disentuh, jadi ulasan `hidden` tetap terhitung.

**Aturan kerja tahap ini (keputusan pemilik):** **Claude menulis tes** (merah dulu), **pemilik menulis kode produk** sampai hijau, Claude memeriksa kodenya, **pemilik yang commit**.

**Constraints tahap 3:**
- `Rating::MAX_PHOTOS = 3`; tipe `image/jpeg`, `image/png`, `image/webp`; maks `5.megabytes` per foto; foto opsional (0 boleh).
- Pesan error persis seperti `ReturnRequest`: `"maksimal 3 foto"`, `"harus berformat JPG, PNG, atau WebP"`, `"maksimal 5 MB per foto"`.
- `enum :status, { visible: 0, hidden: 1 }`, kolom `null: false, default: 0`.
- Bintang ulasan `hidden` tetap dihitung di `average_rating` dan `ratings_total`.
- Pembeli tidak pernah bisa mengubah `status` (tidak ada di strong params). Edit ulasan `hidden` tetap `hidden`.
- Edit tanpa memilih foto baru menjaga foto lama; memilih foto baru mengganti semua.
- Teks untuk pengguna: `"Ulasan ini disembunyikan oleh admin."`, `"Memilih foto baru akan mengganti foto lama."`, label `"Foto (opsional, maks 3, JPG/PNG/WebP, maks 5 MB)"`, menu admin `"Ulasan"`, notice `"Ulasan disembunyikan."` / `"Ulasan ditampilkan kembali."`.

**Review Focus tahap 3:**
1. Edit ulasan tanpa memilih foto baru tidak menghapus foto lama (field file `multiple` mengirim `""`) (Task 10).
2. Edit dengan foto baru yang tidak valid ditolak dan foto lama tetap utuh (Task 10).
3. `rating[status]=visible` yang dikirim manual oleh pembeli diabaikan, baik saat create maupun update ulasan `hidden` (Task 10).
4. Teks dan foto ulasan `hidden` tidak muncul di halaman produk untuk pengunjung lain, tapi pemiliknya melihatnya dengan catatan (Task 11).
5. Customer biasa yang mengirim `PATCH /admin/ratings/:id/hide` ditolak dan status tidak berubah (Task 12).

**Struktur file tahap 3:**

| File | Tugas |
|------|-------|
| `db/migrate/<ts>_add_status_to_ratings.rb` (baru), `app/models/rating.rb` (ubah) | status, foto, validasi, scope |
| `app/controllers/ratings_controller.rb`, `app/views/ratings/_form.html.erb` (ubah) | pembeli mengunggah foto |
| `app/controllers/products_controller.rb`, `app/views/ratings/_review.html.erb`, `_section.html.erb` (ubah), `app/views/ratings/_photos.html.erb` (baru) | menampilkan foto, menyaring `hidden` |
| `config/routes.rb`, `app/views/admin/shared/_sidebar.html.erb` (ubah), `app/controllers/admin/ratings_controller.rb`, `app/views/admin/ratings/index.html.erb` (baru) | moderasi admin |
| `test/models/rating_test.rb`, `test/models/product_test.rb`, `test/controllers/ratings_controller_test.rb`, `test/controllers/product_ratings_test.rb` (ubah), `test/controllers/admin/ratings_controller_test.rb` (baru) | tes (ditulis Claude) |

---

### Task 9: Status dan foto di model `Rating`

**Konsep:** enum dengan default di database, `has_many_attached` + `variant`, validasi kustom untuk lampiran, dan scope dengan `.or`.

**Files:**
- Create: `db/migrate/<ts>_add_status_to_ratings.rb`
- Modify: `app/models/rating.rb`
- Test: `test/models/rating_test.rb`, `test/models/product_test.rb`

**Interfaces:**
- Produces: `ratings.status` (integer, `null: false`, `default: 0`); `Rating#visible?`/`#hidden?`/`#hidden!`/`#visible!`, scope `Rating.visible`/`Rating.hidden`; `Rating::MAX_PHOTOS = 3`; `Rating#photos` (`has_many_attached`, variant `:thumb` `resize_to_limit: [ 160, 160 ]`, `preprocessed: true`, dan `:medium` `resize_to_limit: [ 800, 800 ]`, keduanya `format: :webp`); `Rating.with_review` **berubah arti** menjadi "punya teks ATAU foto" (termasuk `hidden`; penyaringan `visible` dilakukan pemanggil).

- [ ] **Step 1 (Claude): Tulis tes merah** di `rating_test.rb`:
  - `"new ratings are visible by default"` → `assert build_rating.tap(&:save!).visible?`
  - `"photos are optional and up to MAX_PHOTOS are accepted"` → 0 dan 3 foto `valid?`
  - `"more than MAX_PHOTOS photos is rejected"` → 4 foto: `assert_includes errors[:photos], "maksimal 3 foto"`
  - `"photo must be JPG, PNG, or WebP"` → `image/gif`: `assert_includes errors[:photos], "harus berformat JPG, PNG, atau WebP"`
  - `"photo over 5 MB is rejected, exactly 5 MB is accepted"` → `"maksimal 5 MB per foto"`
  - `"with_review includes photo-only ratings and excludes stars-only ones"`
  - `"with_review still includes hidden ratings; visible.with_review does not"`

  Di `product_test.rb`: `"hidden ratings still count toward average and total"` → 5★ visible + 1★ hidden: `ratings_total == 2`, `average_rating == 3.0`.

  Foto dibuat dengan `uploaded_photo` dari `PhotoTestHelper` (sudah ada).
- [ ] **Step 2: Jalankan** `bin/rails test test/models/rating_test.rb test/models/product_test.rb` → merah (`NoMethodError: visible?` / `photos`).
- [ ] **Step 3 (pemilik): Migrasi.** `bin/rails g migration AddStatusToRatings status:integer`, ubah menjadi `null: false, default: 0`, lalu `bin/rails db:migrate`. Diharapkan `t.integer "status", default: 0, null: false` di `ratings` pada `db/schema.rb`. Rating lama otomatis `visible`.
- [ ] **Step 4 (pemilik): Isi `Rating`.** `enum :status, { visible: 0, hidden: 1 }`; `MAX_PHOTOS = 3`; `has_many_attached :photos` dengan blok `variant :thumb` (lihat `Message`); `validate :photos_must_be_valid` (salin dari `ReturnRequest`, tanpa baris "minimal 1 foto", pakai `MAX_PHOTOS`).
- [ ] **Step 5 (pemilik): Ubah scope `with_review`** menjadi "punya teks atau punya foto". `.or` hanya bisa menggabungkan dua `where` pada model yang sama, jadi foto dicek lewat subquery id:
  ```ruby
  where.not(body: nil).or(where(id: ActiveStorage::Attachment.where(record_type: "Rating", name: "photos").select(:record_id)))
  ```
- [ ] **Step 6: Jalankan** perintah Step 2 → hijau. Jalankan juga `test/controllers/product_ratings_test.rb` (harus tetap hijau; daftar ulasan belum menyaring `hidden`, itu Task 11).
- [ ] **Step 7 (Claude): Periksa kode.** **Step 8 (pemilik): Commit.**

---

### Task 10: Pembeli mengunggah foto

**Konsep:** strong params dengan array file, membuang nilai kosong dari field file `multiple`, dan kenapa atribut berbahaya (`status`) tidak boleh di-permit.

**Files:**
- Modify: `app/controllers/ratings_controller.rb`, `app/views/ratings/_form.html.erb`
- Test: `test/controllers/ratings_controller_test.rb`

**Interfaces:**
- Consumes: `Rating#photos`, `Rating::MAX_PHOTOS`, variant `:thumb` (Task 9).
- Produces: form mengirim `rating[photos][]`; `RatingsController#rating_attributes` mengembalikan `stars`, `body`, dan `photos` **hanya bila ada file yang dipilih**.

- [ ] **Step 1 (Claude): Tulis tes merah** di `ratings_controller_test.rb`:
  - `"buyer creates a rating with photos"` → 2 foto tersimpan (`Rating.last.photos.count == 2`)
  - `"update without choosing photos keeps the old photos"` → kirim `photos: [""]` (seperti browser), foto lama tetap 1
  - `"update with new photos replaces the old ones"` → 1 foto lama, kirim 2 baru → `photos.count == 2`, blob lama tidak ada lagi
  - `"invalid new photo on update is rejected and old photos stay"` → kirim `image/gif`, ada `flash[:alert]`, foto lama tetap
  - `"status sent by the buyer is ignored on create"` → `rating: { stars: 4, status: "hidden" }` → `Rating.last.visible?`
  - `"editing a hidden rating keeps it hidden"` → rating `hidden`, PATCH dengan `status: "visible"` dan teks baru → teks berubah, tetap `hidden?`
- [ ] **Step 2: Jalankan** `bin/rails test test/controllers/ratings_controller_test.rb` → merah.
- [ ] **Step 3 (pemilik): Strong params.** `params.expect(rating: [ :stars, :body, photos: [] ])` (sama dengan `ReturnRequestsController`), lalu buang kunci `photos` kalau isinya kosong semua (`compact_blank` lalu cek `empty?`). Tanpa langkah ini `photos: [""]` menghapus foto lama.
- [ ] **Step 4 (pemilik): Form.** Di `_form`, di antara textarea dan tombol: `form.file_field :photos, multiple: true, accept: "image/jpeg,image/png,image/webp"` dengan label dari Constraints. Kalau `my_rating&.photos&.attached?`: tampilkan thumbnail-nya (`image_tag photo.variant(:thumb)`) dan kalimat "Memilih foto baru akan mengganti foto lama." `form_with` otomatis menjadi `multipart` karena ada `file_field`.
- [ ] **Step 5: Jalankan** perintah Step 2 → hijau.
- [ ] **Step 6: Cek di browser** sebagai pembeli completed: kirim 2 foto; ubah teks saja (foto tetap); pilih 1 foto baru (foto lama hilang); pilih 4 foto (ditolak, pesan alert).
- [ ] **Step 7 (Claude): Periksa kode.** **Step 8 (pemilik): Commit.**

---

### Task 11: Foto dan ulasan tersembunyi di halaman produk

**Konsep:** `with_attached_photos` untuk mencegah N+1, partial kecil yang dipakai ulang, dan menampilkan status hanya kepada pemiliknya.

**Files:**
- Create: `app/views/ratings/_photos.html.erb`
- Modify: `app/controllers/products_controller.rb`, `app/views/ratings/_review.html.erb`, `app/views/ratings/_section.html.erb`
- Test: `test/controllers/product_ratings_test.rb`

**Interfaces:**
- Consumes: `Rating.visible`, `Rating.with_review`, `Rating#hidden?`, variant `:thumb` (Task 9).
- Produces: `render "ratings/photos", rating:` → deretan `link_to image_tag(photo.variant(:thumb), alt: "Foto ulasan", loading: "lazy"), url_for(photo.variant(:medium)), target: "_blank", rel: "noopener"` (keputusan pemilik 2026-12-11: tautan ukuran penuh memakai variant `:medium` 800×800, bukan file asli); tidak menampilkan apa pun bila tanpa foto. `@reviews` = `@product.ratings.visible.with_review.with_attached_photos.includes(:user)` (urutan dan paginasi tetap).

- [ ] **Step 1 (Claude): Tulis tes merah** di `product_ratings_test.rb`:
  - `"photo-only review appears in the list with a thumbnail link"` → `assert_select "#rating .review-card a[target=_blank] img"`
  - `"hidden review text and photos are not shown to other visitors"` → teks `"rahasia"` tidak ada di `response.body`; jumlah `.review-card` berkurang; ringkasan tetap `(2 rating)`
  - `"owner of a hidden review sees it with the hidden note"` → `"Ulasan ini disembunyikan oleh admin."` ada, teks miliknya ada di panel
  - `"owner of a visible review does not see the hidden note"`
- [ ] **Step 2: Jalankan** `bin/rails test test/controllers/product_ratings_test.rb` → merah.
- [ ] **Step 3 (pemilik): `ProductsController#show`.** Tambah `.visible` dan `.with_attached_photos` ke `@reviews`.
- [ ] **Step 4 (pemilik): Partial `_photos`** (lihat Interfaces), dipakai di `_review` (di bawah teks) dan di panel "Ulasan Anda" pada `_section`.
- [ ] **Step 5 (pemilik): Catatan tersembunyi** di panel "Ulasan Anda" pada `_section`: kalau `my_rating.hidden?`, tampilkan kalimat dari Constraints di atas isi ulasan.
- [ ] **Step 6: Jalankan** perintah Step 2, lalu `test/controllers/orders_controller_test.rb` (halaman pesanan memakai `_section` yang sama) → hijau.
- [ ] **Step 7: Cek di browser**: thumbnail tampil dan terbuka di tab baru; jumlah query daftar ulasan tidak naik per ulasan (lihat log `bin/dev`).
- [ ] **Step 8 (Claude): Periksa kode.** **Step 9 (pemilik): Commit.**

---

### Task 12: Moderasi ulasan di admin

**Konsep:** namespace admin, `member` route, dan meniru controller yang sudah ada secara utuh.

**Files:**
- Create: `app/controllers/admin/ratings_controller.rb`, `app/views/admin/ratings/index.html.erb`
- Modify: `config/routes.rb`, `app/views/admin/shared/_sidebar.html.erb`
- Test: `test/controllers/admin/ratings_controller_test.rb`

**Interfaces:**
- Consumes: `Rating.with_review`, `Rating.statuses`, `#hidden!`/`#visible!`, `_photos` partial (Task 9, 11).
- Produces: rute `admin_ratings_path`, `hide_admin_rating_path(rating)`, `restore_admin_rating_path(rating)` (PATCH); `Admin::RatingsController#index` (`@status`, `@ratings`: `Rating.with_review.includes(:user, :product).with_attached_photos`, terbaru dulu, filter `?status=`, `.page(params[:page]).per(20)`), `#hide`, `#restore`.

- [ ] **Step 1 (Claude): Tulis tes merah** `test/controllers/admin/ratings_controller_test.rb` (pola `Admin::CommentsControllerTest`):
  - `"guest is redirected to login"`, `"regular customer is denied access to the index"` (`assert_redirected_to root_url`)
  - `"admin sees reviews with full name, email, and hidden content"`
  - `"stars-only ratings are not listed"`
  - `"status filter shows only hidden reviews"` dan `"unknown status shows all"`
  - `"admin hides a review"` / `"admin restores a review"` → status berubah, `flash[:notice]` sesuai Constraints, redirect
  - `"customer cannot hide a review"` → status tetap `visible`
  - `"hiding does not change the product average"` → `average_rating` sebelum == sesudah
- [ ] **Step 2: Jalankan** `bin/rails test test/controllers/admin/ratings_controller_test.rb` → merah (routing error).
- [ ] **Step 3 (pemilik): Rute** di `namespace :admin`, tepat di bawah `resources :comments`: `resources :ratings, only: :index do member { patch :hide; patch :restore } end` (tulis dengan `do ... end` seperti komentar). Cek `bin/rails routes -g admin_rating`.
- [ ] **Step 4 (pemilik): Controller** salin `Admin::CommentsController`, ganti `Comment` → `Rating` dan pesan notice.
- [ ] **Step 5 (pemilik): View** salin `admin/comments/index.html.erb`. Kolom: Waktu, Produk (tautan ke `product_path(..., anchor: "rating")`), Pembeli (nama + email), Bintang (`star_rating`), Isi (`truncate(body, length: 120)` + `render "ratings/photos"`), Status, tombol. Judul "Ulasan"; kosong: "Belum ada ulasan."
- [ ] **Step 6 (pemilik): Sidebar** `admin_nav_link "Ulasan", "star", admin_ratings_path, active: controller_path == "admin/ratings"` di bawah "Diskusi".
- [ ] **Step 7: Jalankan** perintah Step 2 → hijau.
- [ ] **Step 8: Cek di browser** sebagai admin: sembunyikan satu ulasan berfoto, buka halaman produk sebagai tamu (hilang, angka rata-rata sama), tampilkan lagi.
- [ ] **Step 9 (Claude): Periksa kode.** **Step 10 (pemilik): Commit.**

---

### Task 13: Penutup tahap 3

- [ ] **Step 1: Jalankan** `bin/rails test`. Syarat selesai: semua tes rating hijau; failure lain tidak bertambah dari baseline (saat ini 1 failure lama: `NotificationsControllerTest#test_index_is_paginated_20_per_page`, tidak terkait rating).
- [ ] **Step 2:** `bin/rubocop` untuk file yang diubah di tahap 3.
- [ ] **Step 3 (Claude):** ubah baris Status di spec menjadi "tahap 3 selesai". **Step 4 (pemilik): Commit.**

---

# Tahap 4: Rating di kartu produk, urut, dan saring

**Spec:** bagian "Tahap 4: Rating di kartu produk, urut, dan saring" di [desain](../specs/2026-11-26-product-ratings-design.md).

**Tujuan:** Kartu produk menampilkan `★ 4,7 (120)` tanpa N+1, dan daftar produk bisa diurutkan "Rating tertinggi" (skor tertimbang, produk tanpa rating paling bawah) serta disaring "★ 4 ke atas".

**Arsitektur:** Dua kolom cache di `products` (`ratings_count`, `ratings_stars_sum`) dihitung ulang dari tabel `ratings` oleh `after_commit` di `Rating`. Kolom terhitung PostgreSQL `rating_score` (stored + indeks) dipakai untuk mengurutkan. `Product#average_rating`/`ratings_total` membaca kolom, jadi kartu dan halaman produk tidak butuh query rating sama sekali.

**Aturan kerja:** sama seperti tahap 3: **Claude menulis tes merah**, **pemilik menulis kode**, Claude memeriksa, **pemilik commit**.

**Constraints tahap 4:**
- Kolom `products.ratings_count` dan `products.ratings_stars_sum`: integer, `null: false`, `default: 0`. Rating `hidden` tetap dihitung.
- `products.rating_score`: kolom terhitung stored, `NULL` bila `ratings_count = 0`, selain itu `(ratings_stars_sum + 15.0) / (ratings_count + 5)` (5 rating bayangan × 3★). Diberi indeks.
- `?sort=rating` → "Rating tertinggi"; selain itu urutan lama (`created_at: :desc, id: :desc`). `?min_rating=4` → filter; nilai lain diabaikan.
- Filter memakai rata-rata **dibulatkan 1 desimal** ≥ 4 (3,95 ikut; 3,94 tidak); produk tanpa rating tidak ikut.
- Teks: pill `"Terbaru"`, `"Rating tertinggi"`, `"★ 4 ke atas"`; kartu `★ 4,7 (120)` (koma desimal, sama dengan `ratings/_summary`); kosong bila belum ada rating.
- Urut/saring hanya di `products#index`; halaman kategori, favorit, beranda hanya menampilkan bintang di kartu.

**Review Focus tahap 4:**
1. Pembeli mengubah bintang (5 → 2) tanpa membuat rating baru: angka kartu ikut berubah (Task 14).
2. User dihapus beserta ratingnya: angka produk turun dan tidak ada error karena produk/rating sudah hilang (Task 14).
3. Rata-rata 3,95 (tampil "4,0") ikut filter ★4; produk tanpa rating tidak ikut (Task 15).
4. Pill urut/saring tidak membuang pencarian `q` dan kategori yang sedang aktif, dan sebaliknya (Task 17).
5. `?sort=abc`, `?min_rating=9`, `?min_rating=abc` tidak error dan tidak menyaring aneh (Task 17).

**Struktur file tahap 4:**

| File | Tugas |
|------|-------|
| `db/migrate/<ts>_add_rating_cache_to_products.rb` (baru), `app/models/rating.rb`, `app/models/product.rb` (ubah) | kolom cache, hitung ulang, baca dari kolom |
| `db/migrate/<ts>_add_rating_score_to_products.rb` (baru), `app/models/product.rb` (ubah) | skor tertimbang, scope `by_rating`, `min_rating` |
| `app/views/products/_card.html.erb` (ubah) | bintang di kartu |
| `app/controllers/products_controller.rb`, `app/views/products/index.html.erb` (ubah) | urut dan saring |
| `test/models/product_test.rb`, `test/models/rating_test.rb`, `test/controllers/products_controller_test.rb` (ubah) | tes (ditulis Claude) |

---

### Task 14: Kolom cache dan hitung ulang

**Konsep:** kolom cache (denormalisasi), `after_commit`, `update_all` dengan subquery, dan mengisi data lama di migrasi.

**Files:**
- Create: `db/migrate/<ts>_add_rating_cache_to_products.rb`
- Modify: `app/models/rating.rb`, `app/models/product.rb`
- Test: `test/models/rating_test.rb`, `test/models/product_test.rb`

**Interfaces:**
- Produces: `products.ratings_count`, `products.ratings_stars_sum`; `Product.refresh_rating_cache(product_id) -> Integer` (class method, menghitung ulang dari `ratings` untuk satu produk, aman bila produk sudah tidak ada); `Product#ratings_total -> Integer` (= `ratings_count`); `Product#average_rating -> Float | nil` (= `(ratings_stars_sum.to_f / ratings_count).round(1)`, `nil` bila 0).

- [ ] **Step 1 (Claude): Tulis tes merah.** Di `rating_test.rb` (memakai `@product.reload`):
  - `"creating a rating updates the product cache"` → `[ratings_count, ratings_stars_sum] == [1, 5]`
  - `"changing stars updates the cache without changing the count"` → 5 lalu 2: `[1, 2]`
  - `"hidden ratings stay in the cache"` → `hidden!` tidak mengubah `[1, 5]`
  - `"destroying a rating updates the cache"` → `[0, 0]`
  - `"destroying the user removes their stars from the cache"` → 2 pembeli (5★, 3★), hapus satu user → `[1, 3]`
  - `"destroying the product with its ratings does not raise"` → `assert_nothing_raised { @product.destroy! }`

  Di `product_test.rb`: tes "one query" lama diganti `"average_rating and ratings_total need no query"` (`assert_queries_count(0)` pada produk yang dimuat ulang, nilai `3` dan `4.3`); `"product without ratings has total 0 and average nil"` (`assert_queries_count(0)`); `"reload forgets the remembered numbers"` diganti `"reload reads the latest cached numbers"`; `Product.refresh_rating_cache` membetulkan kolom yang sengaja dirusak dengan `update_columns(ratings_count: 99, ratings_stars_sum: 0)`.
- [ ] **Step 2: Jalankan** `bin/rails test test/models/rating_test.rb test/models/product_test.rb` → merah.
- [ ] **Step 3 (pemilik): Migrasi** `bin/rails g migration AddRatingCacheToProducts`: dua `add_column` (lihat Constraints), lalu di `up` isi data lama dengan satu `UPDATE products SET ... = (SELECT ... FROM ratings WHERE ratings.product_id = products.id)`. Pakai `up`/`down` (bukan `change`) karena ada SQL. `bin/rails db:migrate`.
- [ ] **Step 4 (pemilik): `Product.refresh_rating_cache(product_id)`.** Satu `where(id: product_id).update_all(...)` dengan subquery `COUNT(*)` dan `COALESCE(SUM(stars), 0)` dari `ratings` (SQL yang sama dengan migrasi; tulis sekali sebagai konstanta atau method privat dan pakai di keduanya kalau mau). Hapus `rating_stats` dan override `reload`; ubah `average_rating` dan `ratings_total` menurut Interfaces.
- [ ] **Step 5 (pemilik): `Rating`.** `after_commit :refresh_product_rating_cache` (create, update, destroy) yang memanggil `Product.refresh_rating_cache(product_id)`.
- [ ] **Step 6: Jalankan** perintah Step 2, lalu `test/controllers/product_ratings_test.rb` dan `test/controllers/admin/ratings_controller_test.rb` → hijau.
- [ ] **Step 7: Cek data development:** `bin/rails runner 'p Product.all.reject { |p| p.ratings_count == p.ratings.count && p.ratings_stars_sum == p.ratings.sum(:stars) }.map(&:id)'` → `[]`.
- [ ] **Step 8 (Claude): Periksa kode.** **Step 9 (pemilik): Commit.**

---

### Task 15: Skor tertimbang, `by_rating`, dan `min_rating`

**Konsep:** kolom terhitung PostgreSQL (`t.virtual ... stored: true`), indeks, `NULLS LAST`, dan membandingkan angka yang dibulatkan di SQL.

**Files:**
- Create: `db/migrate/<ts>_add_rating_score_to_products.rb`
- Modify: `app/models/product.rb`
- Test: `test/models/product_test.rb`

**Interfaces:**
- Consumes: `ratings_count`, `ratings_stars_sum` (Task 14).
- Produces: `products.rating_score` (decimal, terhitung, berindeks); scope `Product.by_rating` (`rating_score` DESC NULLS LAST, `ratings_count` DESC, `id` DESC); scope `Product.min_rating(stars)` (hanya produk dengan rating, rata-rata dibulatkan 1 desimal ≥ `stars`).

- [ ] **Step 1 (Claude): Tulis tes merah** di `product_test.rb` (rating dibuat lewat helper `rate`, angka cache dari Task 14):
  - `"rating_score is null without ratings and weighted otherwise"` → tanpa rating `nil`; 1×5★ → `3.33` (dibulatkan 2 desimal)
  - `"by_rating puts many good ratings above one perfect rating"` → A (1×5★) di bawah B (10 rating rata-rata 4,7)
  - `"by_rating puts products without ratings last, even below bad ones"` → produk 10×2★ di atas produk tanpa rating
  - `"by_rating breaks ties by number of ratings"`
  - `"min_rating(4) includes an average shown as 4,0 and excludes 3,9"` → 20 rating (19×4★ + 1×3★ = 3,95) ikut; 3,94 tidak ikut (misalnya 50 rating: 47×4★ + 3×3★); produk tanpa rating tidak ikut
- [ ] **Step 2: Jalankan** `bin/rails test test/models/product_test.rb` → merah.
- [ ] **Step 3 (pemilik): Migrasi** `bin/rails g migration AddRatingScoreToProducts`: `add_column :products, :rating_score, :virtual, type: :decimal, as: "<rumus dari Constraints dengan CASE WHEN>", stored: true` lalu `add_index :products, :rating_score`. Komentar di migrasi: angka 5 dan 3 tidak bisa diubah tanpa migrasi baru.
- [ ] **Step 4 (pemilik): Scope** `by_rating` dan `min_rating(stars)` di `Product`. Untuk `min_rating`, pembulatan di SQL: `ROUND(ratings_stars_sum::numeric / ratings_count, 1) >= ?`, didahului `ratings_count > 0` (urutan penting: mencegah pembagian dengan nol). `NULLS LAST` lewat `Arel.sql("rating_score DESC NULLS LAST")`.
- [ ] **Step 5: Jalankan** perintah Step 2 → hijau.
- [ ] **Step 6 (Claude): Periksa kode.** **Step 7 (pemilik): Commit.**

---

### Task 16: Bintang di kartu produk

**Konsep:** partial yang dipakai di banyak halaman, dan membuktikan tidak ada N+1 dengan menghitung query.

**Files:**
- Modify: `app/views/products/_card.html.erb`
- Test: `test/controllers/products_controller_test.rb`

**Interfaces:**
- Consumes: `Product#average_rating`, `#ratings_total` (Task 14), helper `star_rating` tidak dipakai di kartu (terlalu lebar); cukup satu `★`.

- [ ] **Step 1 (Claude): Tulis tes merah** di `products_controller_test.rb`:
  - `"card shows the average and count of rated products"` → `.pick` berisi `★ 4,5 (2)`
  - `"card of a product without ratings shows no stars"` → tidak ada `★` di kartu itu
  - `"rating on cards does not add queries per product"` → jumlah query `get products_url` sama untuk 2 dan 6 produk berating (pola `count_queries` dari `product_ratings_test.rb`)
  - `"category, favorites, and home pages show the stars too"` → masing-masing memuat `★ 4,5 (2)`
- [ ] **Step 2: Jalankan** `bin/rails test test/controllers/products_controller_test.rb` → merah.
- [ ] **Step 3 (pemilik): Kartu.** Di bawah `.pick-name`: kalau `product.ratings_total.positive?`, satu baris kecil `★ <rata-rata> (<jumlah>)`, rata-rata dengan `number_with_precision(..., precision: 1, separator: ",")` seperti `ratings/_summary`. Bintang diberi `text-warning`, baris diberi `aria-label` "Rating 4,5 dari 5, 2 rating".
- [ ] **Step 4: Jalankan** perintah Step 2 → hijau. Cek juga `test/controllers/categories_controller_test.rb`, `test/controllers/favorites_controller_test.rb`, `test/controllers/home_controller_test.rb` bila ada.
- [ ] **Step 5 (Claude): Periksa kode.** **Step 6 (pemilik): Commit.**

---

### Task 17: Urut dan saring di daftar produk

**Konsep:** membaca parameter URL dengan aman (`presence_in`), menggabungkan scope, dan tautan yang membawa parameter lain.

**Files:**
- Modify: `app/controllers/products_controller.rb`, `app/views/products/index.html.erb`
- Test: `test/controllers/products_controller_test.rb`

**Interfaces:**
- Consumes: `Product.by_rating`, `Product.min_rating(4)` (Task 15).
- Produces: di `ProductsController#index`: `@sort` (`"rating"` atau `nil`), `@min_rating` (`4` atau `nil`); helper privat atau di view untuk membuat tautan pill yang membawa `q`, `category`, `sort`, `min_rating` aktif.

- [ ] **Step 1 (Claude): Tulis tes merah** di `products_controller_test.rb`:
  - `"sort=rating orders by weighted score with unrated products last"` → urutan nama di `.pick-name`
  - `"default order stays newest first"`
  - `"min_rating=4 shows only products rated 4 and above"`
  - `"sort and filter combine with search and category"` → `?q=...&category=...&sort=rating&min_rating=4`
  - `"pills keep the other active parameters"` → tautan "Rating tertinggi" membawa `q` dan `category`; pill kategori membawa `sort` dan `min_rating`; pill "★ 4 ke atas" aktif menjadi tautan untuk mematikannya
  - `"odd sort and min_rating values are ignored"` → `sort=abc`, `min_rating=9`, `min_rating=abc` → 200, semua produk tampil, urutan default
  - `"pagination keeps sort and filter"` → tautan halaman 2 membawa `sort=rating`
- [ ] **Step 2: Jalankan** `bin/rails test test/controllers/products_controller_test.rb` → merah.
- [ ] **Step 3 (pemilik): Controller.** `@sort = params[:sort].presence_in(%w[rating])`, `@min_rating = 4 if params[:min_rating] == "4"`; terapkan `min_rating` sebelum paginasi dan `by_rating` sebagai ganti `order` lama bila `@sort`.
- [ ] **Step 4 (pemilik): View.** Baris pill kedua di bawah pill kategori: "Terbaru", "Rating tertinggi", lalu "★ 4 ke atas" (sakelar). Pill kategori dan "Hapus pencarian" ikut membawa `sort`/`min_rating`. Kelas `filter-pill` + `active` seperti yang ada.
- [ ] **Step 5: Jalankan** perintah Step 2 → hijau.
- [ ] **Step 6: Cek di browser:** urutkan "Rating tertinggi", nyalakan ★4, pindah kategori, cari kata, dan pindah halaman; pilihan tetap terbawa.
- [ ] **Step 7 (Claude): Periksa kode.** **Step 8 (pemilik): Commit.**

---

### Task 18: Penutup tahap 4

- [ ] **Step 1: Jalankan** `bin/rails test`. Syarat selesai: semua tes rating dan produk hijau; failure lain tidak bertambah (baseline: 1 failure lama `NotificationsControllerTest#test_index_is_paginated_20_per_page`).
- [ ] **Step 2:** `bin/rubocop` untuk file yang diubah di tahap 4.
- [ ] **Step 3 (Claude):** ubah Status di spec menjadi "tahap 4 selesai". **Step 4 (pemilik): Commit.**
