# Laporan Komentar dan Kontrol Penyalahgunaan — Rencana Belajar & Implementasi

> **Untuk pelaksana:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Rencana ini ditulis sebagai panduan belajar: **pemilik proyek yang mengetik kodenya sendiri**, Claude menjelaskan dan membantu kalau macet. Langkah memakai checkbox (`- [ ]`).

**Tujuan:** Pembeli bisa melaporkan komentar diskusi, komentar yang dilaporkan 3 orang berbeda tersembunyi otomatis, dan admin punya antrean laporan serta bisa membisukan penulisnya.

**Arsitektur:** Tabel baru `comment_reports` (relasi banyak-ke-banyak antara `users` dan `comments` dengan indeks unik) dan kolom `users.muted_at`. Logika hitungan dan sembunyi otomatis ada di model `Comment`; controller tipis. Pola mengikuti `Favorite`/`Rating` (model kecil dengan batas unik), `CommentsController` (rate limit, redirect ke bagian diskusi), dan `Admin::Comments`/`Admin::ReturnRequests` (antrean admin, badge sidebar).

**Tech Stack:** Rails 8.1, PostgreSQL, minitest, kaminari, Bootstrap + `theme.css` yang sudah ada.

**Spec:** [docs/superpowers/specs/2026-12-14-laporan-komentar-design.md](../specs/2026-12-14-laporan-komentar-design.md)

## Global Constraints

- Tabel/model `comment_reports`/`CommentReport`: `user_id` (pelapor), `comment_id`, `reason` (integer enum `{ spam: 0, abusive: 1, irrelevant: 2, other: 3 }`), `note` (string, boleh kosong, maksimal **300**), `status` (integer enum `{ pending: 0, resolved: 1 }`, default 0). Indeks unik `[user_id, comment_id]`, indeks `[comment_id, status]`.
- Kolom `users.muted_at` (datetime, boleh kosong). Terisi berarti dibisukan.
- Ambang sembunyi otomatis: **3** laporan `pending` dari pengguna berbeda (`Comment::REPORT_THRESHOLD = 3`).
- Batas tulis laporan: **10 per menit per pengguna** (`rate_limit`, pola `CommentsController`).
- Nama enum, aksi, dan rute berbahasa Inggris (`hide`, `restore`, `dismiss_reports`, `mute_author`, `unmute`); teks untuk pengguna dan komentar kode berbahasa Indonesia.
- Pelapor wajib login. Tidak boleh melapor komentar sendiri dan komentar yang sudah `hidden`.
- Catatan pelapor selalu di-escape; dilarang `raw`/`html_safe`.
- Setiap tindakan admin pada komentar (sembunyikan, pulihkan, abaikan, bisukan penulis) menyelesaikan laporan `pending` komentar itu.
- Bukan tujuan: filter kata, deteksi duplikat, melapor rating/chat, banding, masa bisu otomatis, audit log, notifikasi.

## Review Focus

Hal yang mudah terlewat; tiap baris punya tesnya di task yang disebut.

1. `reason` di luar daftar (mis. `"foo"` dari permintaan buatan) harus ditolak dengan pesan, bukan error 500 (Task 1 dan 3).
2. Pengguna yang sama melapor dua kali (klik ganda) atau melapor komentar sendiri: hanya satu laporan, ada pesan jelas (Task 1 dan 3).
3. Komentar yang dipulihkan admin tidak langsung tersembunyi lagi oleh satu laporan baru (Task 2 dan 7).
4. `note` berisi `<script>` tampil sebagai teks di antrean admin (Task 6).
5. Admin tidak bisa dibisukan lewat `mute_author` (Task 7).

## Struktur File

| File | Tugas |
|------|-------|
| `db/migrate/*_create_comment_reports.rb`, `*_add_muted_at_to_users.rb` (baru) | Tabel dan kolom |
| `app/models/comment_report.rb` (baru) | Enum, validasi, sembunyi otomatis setelah dibuat |
| `app/models/comment.rb`, `app/models/user.rb` (ubah) | Asosiasi, ambang, `resolve_reports!`, `muted?` |
| `app/controllers/comment_reports_controller.rb` (baru) | `create` untuk pembeli |
| `app/controllers/comments_controller.rb` (ubah) | Tolak pengguna yang dibisukan |
| `app/controllers/products_controller.rb`, `app/views/comments/*`, `app/views/products/show.html.erb` (ubah) | Tautan/formulir "Laporkan" |
| `app/controllers/admin/comment_reports_controller.rb` + `app/views/admin/comment_reports/index.html.erb` (baru) | Antrean laporan |
| `app/controllers/admin/comments_controller.rb`, `admin/customers_controller.rb`, `app/views/admin/customers/show.html.erb` (ubah) | Aksi admin dan buka bisu |
| `app/views/admin/shared/_sidebar.html.erb`, `config/routes.rb` (ubah) | Menu "Laporan" dan rute |
| `test/models/comment_report_test.rb`, `test/controllers/comment_reports_controller_test.rb`, `test/controllers/admin/comment_reports_controller_test.rb` (baru) | Tes |
| `test/models/comment_test.rb`, `user_test.rb`, `test/controllers/comments_controller_test.rb`, `product_discussions_test.rb`, `admin/comments_controller_test.rb`, `admin/customers_controller_test.rb` (ubah) | Tes tambahan |

Jalankan tes per file: `bin/rails test <file>`.

---

### Task 0: Catat kondisi awal

**Konsep:** Sebelum menambah fitur, catat berapa tes yang sudah gagal supaya kamu tahu fitur ini tidak menambahnya.

- [ ] **Step 1: Pastikan di cabang.** `git branch --show-current` → `fitur/laporan-komentar` (sudah dibuat bersama desain).
- [ ] **Step 2: Jalankan seluruh suite.** `bin/rails test`. Diharapkan saat rencana ini ditulis: `1090 runs, 1 failures, 0 errors`; satu kegagalan itu `NotificationsControllerTest#test_index_is_paginated_20_per_page` (fitur notifikasi, tidak terkait). Tuliskan angkamu. **Syarat selesai fitur: jumlah gagal+error tidak bertambah.**

---

### Task 1: Model `CommentReport` (tabel, enum, validasi)

**Konsep:** Satu laporan menghubungkan satu pengguna dengan satu komentar. Aturan "satu orang satu laporan per komentar" dijaga dua lapis: validasi (pesan ramah) dan indeks unik database (jaring pengaman kalau dua permintaan datang bersamaan). `enum ... validate: true` membuat nilai enum yang tidak dikenal menjadi error validasi, bukan `ArgumentError`.

**Files:**
- Create: `db/migrate/*_create_comment_reports.rb`, `app/models/comment_report.rb`, `test/models/comment_report_test.rb`
- Modify: `app/models/comment.rb`, `app/models/user.rb`

**Interfaces:**
- Produces: `CommentReport` dengan `belongs_to :user`, `belongs_to :comment`; `reason` (`spam|abusive|irrelevant|other`), `note`, `status` (`pending|resolved`); konstanta `CommentReport::MAX_NOTE = 300` dan `CommentReport::REASON_LABELS` (hash string → teks Indonesia: `"spam" => "Spam"`, `"abusive" => "Kasar atau menyinggung"`, `"irrelevant" => "Tidak relevan"`, `"other" => "Lainnya"`). `Comment#reports` (`has_many :reports, class_name: "CommentReport", dependent: :destroy`) dan `User#comment_reports` (`has_many`, `dependent: :destroy`).

- [ ] **Step 1: Generate model tanpa fixture.** `bin/rails g model CommentReport user:references comment:references reason:integer note:string status:integer --no-fixture`
- [ ] **Step 2: Rapikan migrasi.** `reason` → `null: false`; `note` → `limit: 300`; `status` → `null: false, default: 0`. Setelah `create_table` tambah `add_index :comment_reports, [:user_id, :comment_id], unique: true` dan `add_index :comment_reports, [:comment_id, :status]`.
- [ ] **Step 3: Migrasikan.** `bin/rails db:migrate`. Diharapkan: `== CreateCommentReports: migrated` dan `db/schema.rb` memuat `create_table "comment_reports"` dengan dua foreign key.
- [ ] **Step 4: Tulis tes yang gagal** di `test/models/comment_report_test.rb`. `setup`: dua `User` (penulis dan pelapor), satu `Product`, satu `Comment` milik penulis. Helper `new_report(**attributes)` mengembalikan `CommentReport.new` valid (pelapor, komentar, `reason: :spam`) yang bisa ditimpa. Tes:
  - `valid with a reason` → `assert new_report.valid?`; status awal `pending?`.
  - `reason is required` → `reason: nil` → `assert_not valid?` dan `assert new_report(reason: nil).tap(&:valid?).errors[:reason].any?`.
  - `an unknown reason is a validation error, not an exception` → `reason: "foo"` tidak melempar `ArgumentError`, `valid?` false, `errors[:reason]` berisi `"tidak valid"`.
  - `note is at most 300 characters` → `note: "a" * 301` invalid; `"a" * 300` valid.
  - `the same user cannot report the same comment twice` → simpan satu, laporan kedua invalid dengan `errors[:base]` berisi `"Anda sudah melaporkan komentar ini."`.
  - `the author cannot report their own comment` → `user: @author` invalid, `errors[:base]` berisi `"Anda tidak dapat melaporkan komentar sendiri."`.
  - `a hidden comment cannot be reported` → `@comment.hidden!` lalu invalid, `errors[:base]` berisi `"Komentar ini sudah disembunyikan."`.
  - `deleting a comment deletes its reports` → `assert_difference "CommentReport.count", -1 do @comment.destroy end`.
- [ ] **Step 5: Jalankan, pastikan gagal.** `bin/rails test test/models/comment_report_test.rb` → gagal (`CommentReport` belum punya isi).
- [ ] **Step 6: Isi `CommentReport`** di `app/models/comment_report.rb`: `belongs_to`, dua enum (`reason` dengan `validate: { message: "tidak valid" }`), konstanta di Interfaces, `validates :note, length: { maximum: MAX_NOTE }`, dan tiga validasi kustom privat yang menambah error ke `:base` dengan teks persis di tes (sudah melapor: `CommentReport.exists?(user_id:, comment_id:)` pada record baru; komentar sendiri; komentar `hidden?`). Lewati bila `user`/`comment` nil supaya tidak error.
- [ ] **Step 7: Hubungkan** `has_many :reports` di `Comment` dan `has_many :comment_reports` di `User` (lihat Interfaces).
- [ ] **Step 8: Jalankan lagi** → hijau.
- [ ] **Step 9: Commit.** `git add -A && git commit -m "feat: model CommentReport dengan validasi satu laporan per komentar"`

---

### Task 2: Sembunyi otomatis dan `resolve_reports!` di `Comment`

**Konsep:** Hitungan ada di model supaya controller mana pun (publik atau admin) memakai aturan yang sama. Laporan `resolved` tidak dihitung, itulah yang membuat komentar yang dipulihkan mulai dari nol.

**Files:**
- Modify: `app/models/comment.rb`, `app/models/comment_report.rb`, `test/models/comment_test.rb`

**Interfaces:**
- Consumes: Task 1 (`Comment#reports`, `CommentReport.pending`/`resolved`).
- Produces: `Comment::REPORT_THRESHOLD = 3`; `Comment#hide_if_reported!` (menyembunyikan komentar `visible` bila jumlah laporan `pending` ≥ ambang; selain itu tidak berbuat apa-apa); `Comment#resolve_reports!` (semua laporan `pending` komentar ini menjadi `resolved`); `Comment.reported` (scope: komentar yang punya laporan `pending`); `after_create_commit` di `CommentReport` memanggil `comment.hide_if_reported!`.

- [ ] **Step 1: Tulis tes yang gagal** di `test/models/comment_test.rb` (helper membuat laporan dari pengguna berbeda: `report_from(user)`; buat beberapa pengguna di tes):
  - `two pending reports leave the comment visible` → `assert comment.reload.visible?`.
  - `the third pending report hides the comment automatically` → `assert comment.reload.hidden?`.
  - `resolved reports are not counted` → dua laporan `resolved` + satu `pending` → tetap `visible?`.
  - `resolve_reports! resolves pending reports of this comment only` → laporan komentar lain tetap `pending?`.
  - `after resolve_reports! one new report does not hide the comment again` → pulihkan (`visible!`), `resolve_reports!`, laporan baru dari pengguna lain → tetap `visible?`.
  - `Comment.reported includes only comments with pending reports` → `assert_equal [ reported_comment ], Comment.reported.to_a`.
- [ ] **Step 2: Jalankan, pastikan gagal.**
- [ ] **Step 3: Implementasi** `hide_if_reported!`, `resolve_reports!` (satu `update_all` pada `reports.pending`), scope `reported` (`where(id: CommentReport.pending.select(:comment_id))`), dan konstanta. Tambah `after_create_commit :hide_comment_if_reported` di `CommentReport` yang memanggil `comment.hide_if_reported!`.
- [ ] **Step 4: Jalankan** `bin/rails test test/models/comment_test.rb test/models/comment_report_test.rb` → hijau.
- [ ] **Step 5: Commit.** `git add -A && git commit -m "feat: komentar tersembunyi otomatis setelah 3 laporan"`

---

### Task 3: Bisukan pengguna dan blokir komentar

**Konsep:** `muted_at` berisi waktu, bukan boolean, supaya admin tahu sejak kapan. `muted?` hanya memeriksa apakah kolomnya terisi.

**Files:**
- Create: `db/migrate/*_add_muted_at_to_users.rb`
- Modify: `app/models/user.rb`, `app/controllers/comments_controller.rb`, `test/models/user_test.rb`, `test/controllers/comments_controller_test.rb`

**Interfaces:**
- Produces: `User#muted?` → Boolean; `User#mute!` (isi `muted_at` dengan `Time.current`); `User#unmute!` (kosongkan). `CommentsController#create` menolak pengguna yang dibisukan.

- [ ] **Step 1: Migrasi.** `bin/rails g migration AddMutedAtToUsers muted_at:datetime` lalu `bin/rails db:migrate`. Diharapkan `db/schema.rb` memuat `t.datetime "muted_at"` di `users`.
- [ ] **Step 2: Tulis tes yang gagal.**
  - `test/models/user_test.rb`: `a new user is not muted`; `mute! makes the user muted`; `unmute! lifts it` (cek `muted?` dan `muted_at`).
  - `test/controllers/comments_controller_test.rb`: `muted user cannot create a comment` → `@user.mute!`, login, `assert_no_difference "Comment.count"`, `assert_redirected_to product_url(@product, anchor: "discussion")`, `assert_equal "Akun Anda dibatasi dan tidak dapat berkomentar.", flash[:alert]`; `muted user cannot reply either` (kirim `parent_id` komentar yang ada); `a user who is not muted still can` (tes yang sudah ada sudah mencakup ini).
- [ ] **Step 3: Jalankan, pastikan gagal.**
- [ ] **Step 4: Implementasi.** Tiga method di `User`. Di `CommentsController` tambah `before_action :reject_if_muted, only: :create` (method privat) yang me-redirect ke `product_path(params[:product_id], anchor: "discussion")` dengan alert dari tes; letakkan setelah `rate_limit`.
- [ ] **Step 5: Jalankan** kedua file tes → hijau.
- [ ] **Step 6: Commit.** `git add -A && git commit -m "feat: pengguna yang dibisukan tidak bisa berkomentar"`

---

### Task 4: Pembeli melaporkan komentar

**Konsep:** Rute dangkal `POST /comments/:comment_id/reports`: komentar sudah menentukan produknya, jadi tidak perlu bersarang di `products`. `params.expect` (Rails 8) memastikan bentuk parameter benar.

**Files:**
- Create: `app/controllers/comment_reports_controller.rb`, `test/controllers/comment_reports_controller_test.rb`
- Modify: `config/routes.rb`

**Interfaces:**
- Consumes: `Comment#reports`, `CommentReport` (Task 1), `Comment#hide_if_reported!` lewat callback (Task 2).
- Produces: `comment_reports_path(comment)` → `POST /comments/:comment_id/reports`; `CommentReportsController#create` dengan parameter `comment_report: { reason:, note: }`, redirect ke `product_path(comment.product, open: comment.parent_id, anchor: "discussion")` dengan notice `"Laporan terkirim. Terima kasih."` atau alert dari `errors.full_messages.to_sentence`.

- [ ] **Step 1: Tulis tes yang gagal** (`setup`: penulis, pelapor, produk, komentar penulis; helper `post_report(comment = @comment, reason: "spam", note: nil)` → `post comment_reports_url(comment), params: { comment_report: { reason:, note: } }`):
  - `guest is redirected to login and creates no report` → `assert_redirected_to new_session_url`.
  - `signed-in buyer reports a comment` → `+1` `CommentReport`, `assert_redirected_to product_url(@product, anchor: "discussion")`, `assert_equal "Laporan terkirim. Terima kasih.", flash[:notice]`, laporan milik `current_user` berstatus `pending`.
  - `reporting a reply redirects with the parent opened` → redirect ke `product_url(@product, open: parent.id, anchor: "discussion")`.
  - `unknown reason creates no report and shows a message` (`reason: "foo"`) → tidak ada laporan, `flash[:alert]` terisi, bukan 500.
  - `reporting twice creates one report` → `assert_difference "CommentReport.count", 1` untuk dua kiriman; alert kedua memuat `"sudah melaporkan"`.
  - `cannot report own comment` → tanpa laporan, alert memuat `"komentar sendiri"`.
  - `three different buyers reporting hide the comment` → tiga pengguna melapor berturut-turut (`sign_in_as` tiap kali) → `assert @comment.reload.hidden?`.
  - `a muted user can still report` → `@reporter.mute!` → laporan dibuat.
  - Rate limit tidak dites (`cache_store` di test `:null_store`), polanya sama dengan `CommentsController`.
- [ ] **Step 2: Jalankan, pastikan gagal** (routing error).
- [ ] **Step 3: Rute.** Di `config/routes.rb` (di luar blok `products`): `resources :comments, only: [] do resources :reports, only: :create, controller: "comment_reports" end`. Cek `bin/rails routes -g comment_reports`.
- [ ] **Step 4: `CommentReportsController#create`** sesuai Interfaces: `Comment.find(params[:comment_id])`, `params.expect(comment_report: %i[reason note])`, simpan dengan `user: current_user`. Tambahkan `rate_limit to: 10, within: 1.minute, only: :create, by: -> { current_user.id }, with: -> { redirect_back fallback_location: root_path, alert: "Terlalu banyak laporan. Coba lagi sebentar." }` (pola `CommentsController`).
- [ ] **Step 5: Jalankan** → hijau.
- [ ] **Step 6: Commit.** `git add -A && git commit -m "feat: pembeli dapat melaporkan komentar"`

---

### Task 5: Tautan "Laporkan" di diskusi produk

**Konsep:** Formulir lipat `<details>` sama seperti tombol "Balas". Untuk menghindari N+1, controller menyiapkan sekali daftar id komentar yang sudah dilaporkan pengguna ini, lalu diteruskan ke partial sebagai local (cara yang sama seperti `product:`).

**Files:**
- Create: `app/views/comments/_report_form.html.erb`
- Modify: `app/controllers/products_controller.rb`, `app/views/products/show.html.erb`, `app/views/comments/_section.html.erb`, `app/views/comments/_comment.html.erb`, `test/controllers/product_discussions_test.rb`

**Interfaces:**
- Consumes: `comment_reports_path(comment)` (Task 4), `CommentReport::REASON_LABELS`, `CommentReport::MAX_NOTE` (Task 1).
- Produces: `@reported_comment_ids` (Array of Integer) di `ProductsController#show`; local `reported_ids:` di partial `comments/section` dan `comments/comment`; partial `comments/report_form` (local `comment:`).

- [ ] **Step 1: Tulis tes yang gagal** di `test/controllers/product_discussions_test.rb`:
  - `guest does not see the report link` → `assert_not_includes response.body, "Laporkan"`.
  - `signed-in buyer sees the report link on someone else's visible comment but not on their own`.
  - `a comment already reported by the buyer shows "Sudah dilaporkan" instead of the form`.
  - `a hidden comment has no report link`.
- [ ] **Step 2: Jalankan, pastikan gagal.**
- [ ] **Step 3: Data.** Di `ProductsController#show` isi `@reported_comment_ids` (array kosong bila tamu; selain itu `current_user.comment_reports.where(comment: @product.comments).pluck(:comment_id)`). Teruskan `reported_ids: @reported_comment_ids` dari `products/show.html.erb` ke `comments/section`, lalu ke setiap render `comments/comment` (termasuk balasan).
- [ ] **Step 4: Tampilan.** Di `_comment.html.erb`, untuk `current_user` yang bukan penulis dan komentar `visible?`: jika `reported_ids.include?(comment.id)` tampilkan teks kecil "Sudah dilaporkan"; selain itu `<details>` dengan ringkasan "Laporkan" yang merender `comments/report_form`. `_report_form.html.erb`: `form_with model: CommentReport.new, url: comment_reports_path(comment)`, `select :reason` dari `CommentReport::REASON_LABELS` (label → key), `text_area :note` (`maxlength: CommentReport::MAX_NOTE`, opsional), tombol "Kirim laporan".
- [ ] **Step 5: Jalankan** `bin/rails test test/controllers/product_discussions_test.rb test/controllers/comments_controller_test.rb` → hijau.
- [ ] **Step 6: Commit.** `git add -A && git commit -m "feat: tautan Laporkan di diskusi produk"`

---

### Task 6: Antrean laporan di panel admin

**Konsep:** Antrean berisi *komentar* yang punya laporan `pending`, bukan daftar laporan mentah, dengan jumlah laporan sebagai kolom virtual (pola `User.with_stats`). Badge sidebar memberi tahu admin ada pekerjaan, seperti "Retur".

**Files:**
- Create: `app/controllers/admin/comment_reports_controller.rb`, `app/views/admin/comment_reports/index.html.erb`, `test/controllers/admin/comment_reports_controller_test.rb`
- Modify: `config/routes.rb`, `app/views/admin/shared/_sidebar.html.erb`, `app/models/comment.rb`

**Interfaces:**
- Consumes: `Comment.reported`, `CommentReport::REASON_LABELS`, `CommentReport.pending` (Task 1, 2).
- Produces: `Comment.with_pending_report_count` (scope: komentar yang dilaporkan lengkap dengan kolom virtual `pending_reports_count`, urut terbanyak lalu terbaru); `admin_comment_reports_path` → `GET /admin/comment_reports`; `Admin::CommentReportsController#index`.

- [ ] **Step 1: Tulis tes yang gagal** di `test/controllers/admin/comment_reports_controller_test.rb` (pola `Admin::CommentsControllerTest`: admin, pelanggan, produk, komentar):
  - `guest is redirected to login`; `regular customer is denied` → `assert_redirected_to root_url`.
  - `admin sees reported comments with report count and reasons` → dua laporan (`spam`, `abusive`) pada satu komentar → halaman memuat isi komentar, `"2"`, `"Spam"`, `"Kasar atau menyinggung"`.
  - `comments without pending reports are not listed`; `resolved reports are not listed`.
  - `the comment with more pending reports comes first`.
  - `a note with HTML is shown as text` → `note: "<script>alert(1)</script>"` → `assert_not_includes response.body, "<script>alert(1)</script>"` dan `assert_includes response.body, "&lt;script&gt;"`.
  - `empty queue shows a message`.
  - `sidebar shows the number of reported comments as a badge`.
- [ ] **Step 2: Jalankan, pastikan gagal.**
- [ ] **Step 3: Rute dan controller.** Di `namespace :admin` tambah `resources :comment_reports, only: :index`. `Admin::CommentReportsController < Admin::BaseController#index`: `Comment.with_pending_report_count.preload(:user, :product, :reports).page(params[:page]).per(20)`. Catatan: pakai `preload`, bukan `includes`, karena `includes` + `group` mengubah kueri menjadi JOIN dan merusak hitungan.
- [ ] **Step 4: Scope `Comment.with_pending_report_count`.** `joins(:reports).merge(CommentReport.pending).group("comments.id").select("comments.*", "COUNT(comment_reports.id) AS pending_reports_count").order("pending_reports_count DESC, comments.id DESC")`.
- [ ] **Step 5: View `index`** mengikuti `admin/comments/index.html.erb`: header "Laporan" dengan eyebrow jumlah, tabel (isi komentar dipotong `truncate(120)`, penulis, tautan produk ke `product_path(..., anchor: "discussion")`, `pending_reports_count`, ringkasan alasan dari laporan `pending` dengan `tally` dan `REASON_LABELS`, catatan pelapor yang ada), `paginate`, dan pesan kosong "Tidak ada laporan." Tombol aksi menyusul di Task 7.
- [ ] **Step 6: Sidebar.** Di `_sidebar.html.erb` setelah "Diskusi": `admin_nav_link "Laporan", "flag", admin_comment_reports_path, active: controller_path == "admin/comment_reports", badge: Comment.reported.count`.
- [ ] **Step 7: Jalankan** `bin/rails test test/controllers/admin` → hijau (sidebar dipakai semua halaman admin).
- [ ] **Step 8: Commit.** `git add -A && git commit -m "feat: antrean laporan komentar di panel admin"`

---

### Task 7: Aksi admin pada laporan

**Konsep:** Semua tindakan admin berujung pada hal yang sama: laporan komentar itu selesai. Pembungkus `Comment.transaction` membuat komentar dan laporan berubah bersama atau tidak sama sekali.

**Files:**
- Modify: `config/routes.rb`, `app/controllers/admin/comments_controller.rb`, `app/views/admin/comment_reports/index.html.erb`, `test/controllers/admin/comments_controller_test.rb`

**Interfaces:**
- Consumes: `Comment#resolve_reports!` (Task 2), `User#mute!` (Task 3), halaman antrean (Task 6).
- Produces: `dismiss_reports_admin_comment_path(comment)` dan `mute_author_admin_comment_path(comment)` (`PATCH`); `hide` dan `restore` yang ada ikut menyelesaikan laporan.

- [ ] **Step 1: Tulis tes yang gagal** di `test/controllers/admin/comments_controller_test.rb` (buat laporan `pending` pada `@visible_comment` di tes yang membutuhkannya):
  - `hide resolves pending reports of the comment`; `restore resolves pending reports too`.
  - `a restored comment is not hidden again by one new report` → pulihkan komentar yang tadinya dilaporkan 3 kali, satu laporan baru → `visible?`.
  - `dismiss_reports resolves reports and keeps the comment visible` → redirect dengan notice `"Laporan diabaikan."`.
  - `mute_author mutes the author, hides the comment and resolves its reports` → notice `"Penulis dibisukan."`; penulis `muted?`.
  - `mute_author refuses to mute an admin` → penulis komentar adalah admin: `assert_not author.reload.muted?`, `flash[:alert]` `"Admin tidak dapat dibisukan."`.
  - `regular customer and guest cannot call dismiss_reports or mute_author` → status laporan dan `muted?` tidak berubah.
- [ ] **Step 2: Jalankan, pastikan gagal.**
- [ ] **Step 3: Rute.** Di blok `member` `resources :comments` (admin) tambah `patch :dismiss_reports` dan `patch :mute_author`.
- [ ] **Step 4: Controller.** Ubah `hide` dan `restore` agar mengubah status dan `resolve_reports!` dalam satu `Comment.transaction`. Tambah `dismiss_reports` dan `mute_author` (yang terakhir menolak penulis `admin?` dengan alert; selain itu `mute!` + `hidden!` + `resolve_reports!` dalam transaksi). Semua `redirect_back fallback_location: admin_comment_reports_path, status: :see_other` dengan notice/alert dari tes.
- [ ] **Step 5: Tombol di antrean.** Di `admin/comment_reports/index.html.erb` tiap baris: `button_to "Abaikan"` (`dismiss_reports`), `"Sembunyikan"` (`hide`), `"Bisukan penulis"` (`mute_author`, dengan `form: { data: { turbo_confirm: "..." } }`), semuanya `method: :patch`.
- [ ] **Step 6: Jalankan** `bin/rails test test/controllers/admin` → hijau.
- [ ] **Step 7: Commit.** `git add -A && git commit -m "feat: admin dapat mengabaikan, menyembunyikan, dan membisukan dari antrean laporan"`

---

### Task 8: Buka bisu dari halaman pelanggan

**Files:**
- Modify: `config/routes.rb`, `app/controllers/admin/customers_controller.rb`, `app/views/admin/customers/show.html.erb`, `test/controllers/admin/customers_controller_test.rb`

**Interfaces:**
- Consumes: `User#muted?`, `User#unmute!`.
- Produces: `unmute_admin_customer_path(user)` (`PATCH`); `Admin::CustomersController#unmute`.

- [ ] **Step 1: Tulis tes yang gagal** (`@admin` sudah login di `setup`):
  - `customer detail shows "Dibisukan" and an unmute button only when muted`.
  - `admin unmutes a customer` → `@user.mute!`, `patch unmute_admin_customer_path(@user)`, `assert_not @user.reload.muted?`, redirect ke `admin_customer_path(@user)` dengan notice `"Bisu dibuka."`.
  - `regular customer cannot unmute` → login sebagai `@user` lain, `muted?` tetap true.
- [ ] **Step 2: Jalankan, pastikan gagal.**
- [ ] **Step 3: Rute** (`member { patch :unmute }` di `resources :customers`), **aksi** `unmute` (`User.find`, `unmute!`, redirect), dan **tampilan**: di header `show.html.erb` bila `@customer.muted?` tampil `pill-tag pill-tag--danger` "Dibisukan sejak dd-mm-yyyy" dan `button_to "Buka bisu"`.
- [ ] **Step 4: Jalankan** `bin/rails test test/controllers/admin/customers_controller_test.rb` → hijau.
- [ ] **Step 5: Commit.** `git add -A && git commit -m "feat: admin dapat membuka bisu pelanggan"`

---

### Task 9: Verifikasi akhir

- [ ] **Step 1: Semua tes fitur.** `bin/rails test test/models/comment_report_test.rb test/models/comment_test.rb test/models/user_test.rb test/controllers/comment_reports_controller_test.rb test/controllers/comments_controller_test.rb test/controllers/product_discussions_test.rb test/controllers/admin` → semua hijau.
- [ ] **Step 2: Seluruh suite.** `bin/rails test`. Jumlah gagal+error tidak boleh lebih besar dari angka di Task 0 (satu kegagalan notifikasi yang sudah ada).
- [ ] **Step 3: Gaya dan keamanan.** `bin/rubocop app test config db` dan `bin/brakeman -q` tanpa temuan baru.
- [ ] **Step 4: Coba di browser** (`bin/dev`): login sebagai tiga pelanggan berbeda dan laporkan satu komentar → pada laporan ketiga komentar berubah menjadi "(komentar disembunyikan oleh admin)"; login admin, buka "Laporan" (badge di sidebar), coba Abaikan, Sembunyikan, Bisukan penulis; login sebagai penulis yang dibisukan dan pastikan komentar baru ditolak; buka detail pelanggan dan klik "Buka bisu".
- [ ] **Step 5: Tinjau cabang.** `git log --oneline main..HEAD` memuat satu commit per task; lalu putuskan penggabungan (superpowers:finishing-a-development-branch).
