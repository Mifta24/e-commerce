# Rating Produk dari Pembeli — Desain Singkat

Tanggal: 2026-11-26 (tahap 2 ditambahkan 2026-11-27, tahap 3 dan 4 ditambahkan 2026-12-11). Status: tahap 1 (bintang) dan tahap 2 (teks ulasan) selesai, termasuk pengaman agregat (check constraint bintang, satu query rata-rata+jumlah, klik ganda tidak error 500); tahap 3 (foto + moderasi admin) selesai 2026-12-11 (rencana: plans/2026-11-26-rating-produk.md, Task 9–13). Tahap 4 (rating di kartu produk, urut dan saring) selesai 2026-12-11 (rencana: Task 14–18).

## Tujuan dan alasan
Calon pembeli ingin tahu seberapa puas pembeli sebelumnya. Halaman produk menampilkan rata-rata bintang dan jumlah rating. Hanya user yang pesanannya sudah `completed` dan berisi produk itu yang boleh memberi rating, supaya angkanya bisa dipercaya. Fitur ini juga bahan belajar Rails untuk pemilik proyek, jadi polanya harus mudah diikuti dan mirip kode yang sudah ada (`Favorite`, `CommentsController`).

## Bukan tujuan
- Teks ulasan di tahap 1 (masuk di tahap 2). Foto dan moderasi admin masuk di tahap 3.
- Menghapus rating.
- Label "Verified Purchase" (tidak perlu: semua rating pasti dari pembeli).
- Counter cache rata-rata (ditambahkan nanti kalau daftar produk perlu menampilkannya).
- Rating per pesanan: user yang membeli produk yang sama dua kali tetap punya satu rating per produk.

## Anti-tujuan (dianggap gagal walau secara teknis jalan)
- User yang belum punya pesanan `completed` berisi produk itu bisa menyimpan rating, misalnya lewat request manual tanpa form.
- Pesanan `pending`, `paid`, `shipped`, atau `canceled` dianggap sudah membeli.
- Satu user punya lebih dari satu rating untuk produk yang sama.
- Nilai di luar 1–5 tersimpan.

## Pendekatan yang dipertimbangkan
1. **Model `Rating` sendiri (user, product, bintang 1–5) (dipilih pemilik).** Aturan "sudah beli" dicek lewat validasi model. Satu tempat, mudah dipelajari, pola sama dengan `Favorite`.
2. Rating menempel ke `OrderItem`. Ditolak: bukti beli tertanam di struktur data, tetapi pembelian ulang menghasilkan dua baris yang bisa dinilai dan query rata-rata per produk lebih berbelit.
3. Kolom `rating` di `Comment`. Ditolak: mencampur diskusi berbalas dan bermoderasi dengan satu nilai per user per produk.

## Keputusan pemilik
- Verified = pesanan berstatus `completed`. **Diperbarui 2026-12-14 ([Desain Pesanan Sampai](2026-12-11-pesanan-sampai-design.md)):** retur kini hanya bisa diajukan dari pesanan `delivered`, jadi pesanan `completed` final dan tidak pernah punya retur baru. Retur yang masih berjalan (`requested`/`approved`/`shipped_back`) menunda penyelesaian dan menyembunyikan form rating untuk pesanan `completed` lama. Retur yang berakhir tanpa refund (ditolak, barang tidak layak, tidak sampai, kedaluwarsa, dibatalkan) tidak menghalangi rating. Pesanan `delivered` belum bisa menilai. **Ditegaskan 2026-12-11:** pesanan berstatus `returned` tidak dihitung (fitur retur sempat menambahkannya ke `User#purchased?`, lalu dihapus pemilik). Akibatnya: pembeli yang meretur tidak bisa memberi rating, rating yang ia buat sebelum retur tidak bisa diubah lagi, tetapi bintangnya tetap dihitung di rata-rata.
- Hanya pembeli `completed` yang boleh memberi rating (form disembunyikan untuk yang lain dan server menolak kiriman manual).

## Desain (pilihan saya, belum disebut pemilik secara rinci)

**Data.** Tabel `ratings`: `user_id` (wajib), `product_id` (wajib), `stars` (integer, wajib), timestamps. Indeks unik `[user_id, product_id]` dan indeks `product_id`.

**Model `Rating`.**
- `belongs_to :user`, `belongs_to :product`.
- Validasi `stars` berupa bilangan bulat 1–5.
- Validasi keunikan `user_id` dengan scope `product_id` (pesan Indonesia, mengikuti `Favorite`).
- Validasi khusus: user harus punya pesanan `completed` yang berisi produk ini (`Order.completed` digabung dengan `order_items`).
- `Product` dan `User`: `has_many :ratings, dependent: :destroy`.
- Method di `Product` untuk rata-rata (`ratings.average(:stars)`) dan jumlah rating, dihitung saat halaman dibuka.
- Method di `User` atau `Product` untuk menjawab "apakah user ini boleh memberi rating produk ini?". Dipakai bersama oleh tampilan dan validasi supaya aturannya tidak ganda.

**Rute.** `resources :products do resource :rating, only: %i[create update] end`. Satu rating per user per produk, jadi tunggal (`resource`).

**Controller `RatingsController`.** Wajib login (mengikuti `Authentication` yang sudah ada). `create` dan `update` mencari rating milik `current_user` untuk produk itu. Gagal validasi: redirect ke halaman produk dengan pesan error. `rate_limit` seperti `CommentsController`.

**Tampilan di `products/show`.**
- Semua orang melihat rata-rata dan jumlah rating ("Belum ada rating" kalau kosong).
- Pembeli `completed`: form bintang 1–5, terisi nilai lama kalau sudah pernah memberi (tombol "Ubah").
- User login yang belum beli: tidak ada form, boleh ada keterangan singkat "Rating dibuka setelah pesanan selesai".
- Pengunjung belum login: tidak ada form.

**Pengujian.** Tes model: lolos untuk pembeli `completed`; ditolak untuk status lain, untuk produk yang tidak ada di pesanan itu, bintang di luar 1–5, dan duplikat. Tes controller: wajib login, user tak berhak ditolak server, ubah rating berhasil. Tes tampilan: form muncul hanya untuk pembeli yang berhak.

## Tahap 2: Teks ulasan

**Alasan.** Pemilik menilai rating yang hanya bintang kurang berguna; pembeli biasanya menulis alasannya. Keputusan pemilik: dikerjakan bertahap (pendekatan A): bintang, lalu teks, lalu foto dan moderasi.

**Tujuan.** Pembeli completed bisa menulis teks bersama bintang (atau mengubahnya), dan halaman produk menampilkan daftar ulasan bertulis.

**Bukan tujuan tahap 2.** Foto, moderasi admin (sembunyikan/pulihkan), balasan ke ulasan, tombol "membantu", hapus ulasan.

**Anti-tujuan.** Teks ulasan dirender sebagai HTML mentah (celah XSS); ulasan dengan teks lebih dari batas tersimpan; mengubah ulasan milik orang lain.

**Desain (pilihan saya, belum disetujui pemilik).**
- **Data.** Kolom `body` (text, boleh kosong) di tabel `ratings`. Rating bintang saja tetap sah; teks opsional. Konstanta `Rating::MAX_BODY = 1000` (sama dengan komentar).
- **Model.** `validates :body, length: { maximum: MAX_BODY }`. Teks yang hanya spasi dianggap kosong (`normalizes :body` mengubahnya menjadi `nil`).
- **Controller.** `RatingsController` menerima `rating[body]` di samping `rating[stars]`; strong params menjadi `%i[stars body]`. Alur `create`/`update` tidak berubah.
- **Form.** Satu form: radio bintang + textarea "Tulis ulasan (opsional)" dengan `maxlength`. Tombol tetap "Beri Rating"/"Ubah Rating".
- **Daftar ulasan.** Di bagian `#rating`, di bawah ringkasan: hanya rating yang punya teks, terbaru dulu, 5 per halaman dengan `Kaminari`. Parameter halaman bernama `ulasan_page` (bukan `reply_page`, yang dipakai komentar). Tiap ulasan: nama user (tersamar), bintang, tanggal, teks. **Keputusan pemilik:** rating bintang-saja tidak tampil di daftar, dan nama ditampilkan tersamar, contoh "bu**" untuk "Budi". Aturan penyamaran (pilihan saya): dua huruf pertama nama sesuai penulisannya + "**"; nama yang hanya satu atau dua huruf menampilkan satu huruf + "**"; nama dipotong spasi di tepi sebelum disamarkan. Penyamaran hanya di daftar ulasan; komentar diskusi tidak berubah. Teks memakai `simple_format(h(body))`, tidak pernah `raw`/`html_safe`. Rating tanpa teks tetap dihitung di rata-rata tetapi tidak muncul di daftar.
- **Pengujian (di akhir, sesuai keputusan pemilik).** Teks > 1000 ditolak; teks spasi saja tersimpan `nil`; `<script>` tampil sebagai teks; daftar hanya memuat rating bertulis; paginasi tidak bentrok dengan `reply_page`.
- **Risiko yang diterima.** Sampai tahap 3, admin belum bisa menyembunyikan ulasan yang melanggar.

## Tahap 3: Foto ulasan dan moderasi admin

**Alasan.** Pemilik ingin pembeli bisa melampirkan foto di ulasan, seperti di marketplace lain. Foto ulasan tampil untuk semua pengunjung (beda dengan foto retur yang hanya dilihat pembeli dan admin), jadi admin harus bisa menyembunyikan ulasan yang tidak pantas. **Keputusan pemilik:** foto dan moderasi dikerjakan sekaligus.

**Tujuan.**
- Pembeli yang boleh memberi rating bisa melampirkan foto saat memberi atau mengubah ulasan.
- Daftar ulasan di halaman produk menampilkan thumbnail foto yang bisa diklik untuk ukuran penuh.
- Admin bisa menyembunyikan dan menampilkan kembali ulasan dari halaman admin "Ulasan".

**Bukan tujuan tahap 3.** Menghapus atau mengganti foto satu per satu, notifikasi ke pembeli saat ulasannya disembunyikan, alasan moderasi, moderasi per foto, video, balasan penjual ke ulasan.

**Anti-tujuan (gagal walau jalan).**
- Teks atau foto ulasan yang disembunyikan masih tampil untuk pengunjung lain di halaman produk.
- Pembeli bisa membuat ulasan tersembunyi tampil lagi dengan mengeditnya.
- Menyembunyikan ulasan mengubah rata-rata atau jumlah rating (lihat keputusan di bawah).
- File selain JPG/PNG/WebP, file lebih dari 5 MB, atau lebih dari 3 foto tersimpan.
- Mengedit ulasan tanpa memilih foto baru menghapus foto lama.
- Non-admin bisa membuka halaman admin "Ulasan" atau menjalankan sembunyikan/tampilkan.

**Keputusan pemilik.**
- **Bintang ulasan tersembunyi tetap dihitung** di rata-rata dan jumlah rating. Yang disembunyikan hanya konten (teks dan foto). Alasannya: bintang berasal dari pembeli terverifikasi; kalau menyembunyikan juga menghapus bintang, rating 1★ bisa "dibersihkan" dan angka rata-rata tidak lagi bisa dipercaya.
- **Ulasan tersembunyi tetap tersembunyi walau diedit pembeli.** Pembeli masih bisa mengubah bintang, teks, dan foto, dan melihat catatan "Ulasan ini disembunyikan oleh admin" di panel ulasannya sendiri. Ulasan tampil lagi hanya kalau admin menekan "Tampilkan".

**Pendekatan.**
1. **Enum `status` (`visible`/`hidden`) di `ratings` + `has_many_attached :photos` di `Rating` (dipilih pemilik).** Menggabungkan dua pola yang sudah ada: moderasi `Comment`/`Admin::CommentsController` dan validasi foto `ReturnRequest`. Tidak ada pola baru.
2. Model `ReviewPhoto` terpisah agar tiap foto bisa disembunyikan sendiri. Ditolak: pemilik memutuskan yang disembunyikan seluruh ulasan, jadi tabel tambahan tidak memberi manfaat.
3. Kolom `hidden_at` sebagai pengganti enum. Ditolak: mencatat waktu, tetapi berbeda gaya dari `Comment` untuk hal yang sama.

**Desain (pilihan saya, disetujui bersama pendekatan).**
- **Data.** Kolom `status` (integer, `null: false`, `default: 0`) di `ratings`; `enum :status, { visible: 0, hidden: 1 }` seperti `Comment`. Ulasan lama otomatis `visible`. Foto lewat Active Storage, tanpa kolom baru.
- **Model `Rating`.**
  - `has_many_attached :photos` dengan `variant :thumb` (misalnya `resize_to_limit: [ 160, 160 ]`, seperti `Message#photo`).
  - Validasi foto opsional (0 sampai 3), JPG/PNG/WebP, maksimal 5 MB per foto. Pesan dan cara cek meniru `ReturnRequest#photos_must_be_valid`, tanpa syarat minimal 1. Konstanta `MAX_PHOTOS = 3`.
  - Scope daftar ulasan berubah: hanya `visible`, dan punya teks **atau** foto. Ulasan foto-saja ikut tampil.
  - `average_rating` dan `ratings_total` di `Product` **tidak berubah**: tetap menghitung semua rating, termasuk yang `hidden`.
- **Controller pembeli (`RatingsController`).** Strong params menerima `photos: []` di samping `stars` dan `body`. `create`/`update` tidak pernah menerima atau mengubah `status`. Edit tanpa memilih foto baru menjaga foto lama: field file `multiple` mengirim nilai kosong, jadi `photos` dibuang dari atribut kalau isinya kosong (kalau tidak, Active Storage mengganti foto lama dengan "tidak ada"). Memilih foto baru mengganti semua foto lama.
- **Form.** `file_field :photos, multiple: true, accept: "image/jpeg,image/png,image/webp"` dengan label "Foto (opsional, maks 3, JPG/PNG/WebP, maks 5 MB)". Kalau sudah ada foto, tampilkan thumbnail-nya dan keterangan "Memilih foto baru akan mengganti foto lama."
- **Halaman produk.**
  - Daftar ulasan: thumbnail di bawah teks, tiap thumbnail menjadi tautan ke foto ukuran penuh (`target="_blank"`). Query daftar memuat foto sekaligus (`with_attached_photos`) agar tidak N+1.
  - Panel "Ulasan Anda": kalau `hidden`, tampilkan "Ulasan ini disembunyikan oleh admin." di atas isi ulasan. Pembeli tetap melihat teks dan foto miliknya sendiri.
- **Admin.**
  - Rute `namespace :admin` → `resources :ratings, only: :index do member { patch :hide; patch :restore } end`, sama dengan komentar.
  - `Admin::RatingsController` meniru `Admin::CommentsController`: `index` dengan filter `?status=` (Semua / Tampil / Disembunyikan), 20 per halaman, terbaru dulu, `includes(:user, :product)` + foto; `hide` dan `restore` lalu `redirect_back`.
  - Tampilan: produk, nama dan email pembeli (tidak disamarkan), bintang, tanggal, teks, thumbnail, status, dan tombol Sembunyikan/Tampilkan. Hanya ulasan yang punya teks atau foto yang perlu dimoderasi, jadi daftar admin memakai syarat yang sama (bintang-saja tidak muncul).
  - Menu sidebar admin "Ulasan" di bawah "Diskusi".
- **Pengujian (ditulis Claude, kode ditulis pemilik).** Model: foto opsional, maks 3, tipe dan ukuran ditolak; scope daftar mengecualikan `hidden` dan bintang-saja, menyertakan foto-saja; rata-rata dan jumlah tetap menghitung `hidden`. Controller pembeli: unggah foto saat create; edit tanpa foto baru menjaga foto lama; foto baru mengganti; `status` dari params diabaikan; edit ulasan `hidden` tetap `hidden`. Halaman produk: teks dan foto ulasan `hidden` tidak tampil untuk pengunjung lain; pemiliknya melihat catatan "disembunyikan". Admin: non-admin ditolak; filter status; sembunyikan dan tampilkan bekerja.

**Risiko yang diterima.**
- URL foto Active Storage yang sudah pernah dibuka (misalnya disalin seseorang) tetap bisa diakses walau ulasannya disembunyikan, karena foto tidak dihapus (supaya bisa ditampilkan kembali). Halaman produk tidak lagi menautkannya.
- Tanpa notifikasi, pembeli baru tahu ulasannya disembunyikan saat membuka halaman produk atau pesanannya.

## Tahap 4: Rating di kartu produk, urut, dan saring

**Alasan.** Pembeli ingin membandingkan produk dari daftar tanpa membuka satu per satu. Menghitung rata-rata per kartu dengan query terpisah membuat N+1 di empat halaman yang memakai `products/_card` (daftar produk, kategori, favorit, beranda). **Keputusan pemilik:** sekalian bisa mengurutkan "Rating tertinggi" dan menyaring "★ 4 ke atas".

**Tujuan.**
- Kartu produk menampilkan `★ 4,7 (120)` tanpa query tambahan per kartu.
- Halaman daftar produk punya urutan "Terbaru" (default) dan "Rating tertinggi", serta filter "★ 4 ke atas", yang bisa digabung dengan pencarian dan filter kategori yang sudah ada.
- Halaman produk membaca rata-rata dan jumlah dari kolom, bukan query.

**Bukan tujuan.** Urut/saring di halaman kategori (`categories/show`), favorit, dan beranda (cukup menampilkan bintang; daftar produk sudah punya filter kategori). Filter selain ★4. Rata-rata seluruh toko sebagai rating bayangan. Menampilkan skor urutan kepada pembeli.

**Anti-tujuan.**
- Angka di kartu berbeda dengan halaman produk, atau tidak berubah setelah rating dibuat, diubah bintangnya, atau dihapus (termasuk saat user dihapus).
- Produk dengan 1 rating 5★ berada di atas produk dengan 120 rating rata-rata 4,7 pada "Rating tertinggi".
- Produk tanpa rating berada di atas produk yang punya rating pada "Rating tertinggi".
- Produk yang kartunya menampilkan "★ 4,0" tidak muncul di filter "★ 4 ke atas".
- Nilai `sort`/`min_rating` yang aneh membuat error.

**Keputusan pemilik.**
- Urutan "Rating tertinggi" memakai **skor tertimbang** (setiap produk dianggap punya rating bayangan bernilai tengah), bukan rata-rata biasa atau batas minimal.
- Produk tanpa rating **selalu paling bawah** pada "Rating tertinggi".
- Angka dijaga dengan **menghitung ulang setelah setiap perubahan rating** (bukan menambah/mengurangi selisih, bukan trigger database).

**Pendekatan (cara menjaga angka).**
1. **Hitung ulang setelah commit (dipilih pemilik).** Mudah dipahami, memperbaiki diri sendiri bila angka pernah meleset, perubahan bintang otomatis benar. Biaya: query tambahan per penulisan rating, yang jarang terjadi.
2. `Product.update_counters` dengan selisih. Ditolak: angka yang meleset tetap salah selamanya, dan kasus ubah bintang rawan salah.
3. Trigger PostgreSQL. Ditolak: logika tersembunyi di SQL, sulit dibaca dan dites dengan cara yang dipelajari pemilik.

**Desain (pilihan saya, disetujui bersama pendekatan).**
- **Data.** Di `products`: `ratings_count` (integer, `null: false`, `default: 0`) dan `ratings_stars_sum` (integer, `null: false`, `default: 0`). Kolom terhitung PostgreSQL `rating_score` (`t.virtual ..., stored: true`, decimal): `NULL` bila `ratings_count = 0`, selain itu `(ratings_stars_sum + 15.0) / (ratings_count + 5)` (5 rating bayangan bernilai 3★). Indeks pada `rating_score`. Migrasi mengisi kedua kolom untuk rating yang sudah ada. Konstanta 5 dan 3 ditulis di SQL kolom; mengubahnya berarti migrasi baru (dicatat di komentar `Product`).
- **Menjaga angka.** `Rating` memakai `after_commit` (create, update, destroy) untuk menghitung ulang angka produknya dari tabel `ratings`. Pilihan saya: satu `update_all` dengan subquery `COUNT(*)` dan `COALESCE(SUM(stars), 0)` pada `Product.where(id: product_id)`, supaya tidak error saat produknya ikut terhapus dan tidak memakai objek produk yang basi. Rating `hidden` tetap dihitung.
- **Model `Product`.** `ratings_total` membaca `ratings_count`; `average_rating` = `ratings_stars_sum / ratings_count` dibulatkan 1 desimal, `nil` bila 0. Method `rating_stats` dan override `reload` dari tahap pengaman agregat dihapus karena tidak diperlukan lagi. Scope `by_rating` (`rating_score` DESC NULLS LAST, lalu `ratings_count` DESC, `id` DESC) dan `min_rating(4)` (rata-rata **dibulatkan 1 desimal** ≥ 4, jadi sama dengan yang tampil; produk tanpa rating tidak ikut).
- **Daftar produk (`ProductsController#index`).** `?sort=rating` memakai `by_rating`; nilai lain atau kosong = urutan sekarang (terbaru). `?min_rating=4` memakai `min_rating(4)`; nilai lain diabaikan. Pill "Terbaru" / "Rating tertinggi" dan pill sakelar "★ 4 ke atas" di bawah pill kategori; setiap tautan pill membawa `q`, `category`, `sort`, `min_rating` yang sedang aktif. Paginasi membawa parameter (Kaminari sudah melakukannya).
- **Kartu produk.** Di bawah nama: `★ 4,7 (120)` dengan pemformatan yang sama seperti ringkasan di halaman produk (koma desimal). Tidak ada apa-apa bila belum ada rating. Tidak ada query baru.
- **Pengujian (ditulis Claude, kode ditulis pemilik).** Model: angka berubah setelah create, ubah bintang, hapus rating, dan hapus user; rating `hidden` tetap terhitung; migrasi mengisi data lama; `by_rating` mengurutkan contoh A (1×5★) di bawah B (banyak 4,7★) dan produk tanpa rating paling bawah; `min_rating(4)` memasukkan rata-rata 3,95 (tampil 4,0) dan mengecualikan 3,94 serta produk tanpa rating. Controller/tampilan: kartu menampilkan angka, tanpa rating tidak menampilkan apa-apa; daftar produk dengan banyak produk tidak menambah query per kartu; `sort`/`min_rating` aneh tidak error; parameter digabung dengan `q` dan `category`. Tes tahap pengaman agregat yang mengharuskan "1 query" disesuaikan menjadi "0 query" karena angka kini dibaca dari kolom.

**Risiko yang diterima.** Dua penulisan rating yang hampir bersamaan bisa sesaat menghasilkan angka basi; penulisan berikutnya atau commit terakhir membetulkannya. `update_column`/SQL langsung pada `ratings` tidak memicu hitung ulang.

## Cara kerja
Dikerjakan bertahap sambil belajar: pemilik menulis kode, saya menjelaskan tiap langkah, mengecek, dan menjalankan tes. Urutan: migrasi → model + tes → controller + rute → tampilan.

## Diserahkan ke pembuat
Nama kolom dan method persisnya, teks pesan error, tampilan bintang (HTML/CSS biasa atau karakter ★), dan letak bagian rating di halaman produk (dekat nama produk atau di atas bagian diskusi).
