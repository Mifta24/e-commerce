# Job Background, Email, Notifikasi, Retry, dan Jadwal — Rencana Belajar & Implementasi

> **Untuk pelaksana:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans. Rencana ini adalah **panduan belajar**: pemilik proyek yang mengetik kodenya sendiri; Claude menjelaskan konsep di awal tiap task, memberi tugas, dan mereview hasilnya. Langkah memakai checkbox (`- [ ]`). Langkah "Commit" hanya dijalankan kalau pemilik memintanya.

**Tujuan:** Setiap kejadian penting pada pesanan memicu job Sidekiq yang membuat notifikasi dalam aplikasi dan mengirim email, dengan retry yang aman dan pengingat terjadwal untuk pesanan belum dibayar.

**Arsitektur:** Active Job tetap menjadi API; Sidekiq di atas Redis menjadi mesinnya di semua environment (Solid Queue dibuang di Task 6). Satu pintu masuk, `Notifier.call(kind, record)`, dipanggil di akhir method transisi yang sudah ada; ia menunggu transaksi selesai, lalu meng-enqueue `NotificationJob` (membuat baris `Notification`, realtime lewat Turbo Streams) dan, untuk jenis tertentu, `OrderMailer.<kind>(record).deliver_later`. Kegagalan enqueue hanya dicatat di log, tidak menggagalkan transisi. Jadwal memakai `sidekiq-cron` (hanya production).

**Tech Stack:** Rails 8.1, PostgreSQL, Sidekiq + Redis (`redis-dev`), `sidekiq-cron`, Action Mailer + Mailpit (development), Turbo Streams + Action Cable (Redis), Minitest.

**Spec:** [docs/superpowers/specs/2026-12-07-job-email-notifikasi-design.md](../specs/2026-12-07-job-email-notifikasi-design.md)

## Global Constraints
- Rails 8.1, PostgreSQL, Minitest; ikuti pola kode yang ada (transisi di model, job di `app/jobs`, pengaturan lewat `Rails.configuration.x` di `config/initializers`).
- Backend job: Sidekiq di atas Redis di semua environment, menggantikan Solid Queue. Active Job tetap API-nya.
- Redis `redis-dev` (redis:7, port 6379): jangan menghapus data lain; ActionCable dev memakai `/1`, cache dev memakai `/0`, Sidekiq memakai database terpisah (`/2`).
- Hanya variabel `.env` yang dibutuhkan yang disentuh (`SIDEKIQ_REDIS_URL` baru); nilai `.env` tidak dicetak.
- Jadwal job hanya aktif di production (seperti `recurring.yml` sekarang).
- Tidak ada penghapusan destruktif: folder `db/queue_migrate`, `db/cable_migrate` dan database production `queue`/`cable` dibiarkan.
- Teks UI dan isi email dalam bahasa Indonesia. Jangan menulis ulang logika bisnis transisi; hanya tambah pemanggilan di akhirnya.
- Pesan chat tidak dinotifikasi. Tanpa web push/SMS/WhatsApp, tanpa preferensi notifikasi, tanpa email digest.

## Review Focus
Kondisi yang tidak disebut spec tetapi paling mungkin menggigit; tiap baris punya tes di task yang ditunjuk.
1. Redis/Sidekiq mati saat transisi terjadi → pembayaran tetap terkonfirmasi, tidak ada 500 (Task 2).
2. Job dijalankan/di-retry dua kali → hanya satu notifikasi per (pengguna, jenis, objek) (Task 3).
3. Pengguna B membuka/menandai dibaca notifikasi milik A → 404, data A tidak berubah (Task 4).
4. Objek sudah terhapus saat job jalan → job dibuang, tidak crash-loop (Task 5).
5. Pengingat untuk pesanan yang sudah dibayar/dibatalkan/menunggu verifikasi/sudah pernah diingatkan → tidak dikirim (Task 7).

## Peta file
- Buat: `config/sidekiq.yml`, `config/initializers/sidekiq.rb`, `app/constraints/admin_constraint.rb`, `app/services/notifier.rb`, `app/mailers/order_mailer.rb` + `app/views/order_mailer/*`, `app/models/notification.rb`, `app/jobs/notification_job.rb`, `app/controllers/notifications_controller.rb` + `app/views/notifications/*`, `app/helpers/notifications_helper.rb`, `config/schedule.yml`, `app/jobs/send_unpaid_reminders_job.rb`, `config/initializers/mail_delivery.rb`
- Ubah: `Gemfile`, `config/application.rb`, `config/environments/{test,development,production}.rb`, `config/cable.yml`, `config/routes.rb`, `config/puma.rb`, `config/deploy.yml`, `.github/workflows/ci.yml`, `app/jobs/application_job.rb`, `app/models/{order,payment,return_request,user}.rb`, `app/controllers/{payments,return_requests}_controller.rb`, `app/controllers/admin/refunds_controller.rb`, `app/services/payment_event_processor.rb`, `app/views/shared/_navbar.html.erb`, `config/initializers/payment.rb`
- Hapus (Task 6): `config/recurring.yml`, `config/queue.yml`, gem `solid_queue`/`solid_cable`.

---

### Task 1: Sidekiq + Redis menggantikan adapter lama (Tahap 1)

**Konsep untuk dipelajari:** apa itu antrean job (producer → Redis → worker), beda proses web vs proses worker, mengapa `queue_adapter` di development sekarang `:async` (job hilang saat server restart), dan mengapa tes memakai adapter `:test`.

**Files:**
- Modify: `Gemfile`, `config/application.rb`, `config/environments/test.rb`, `config/environments/production.rb`, `config/routes.rb`, `.github/workflows/ci.yml`, `.env` (tambah `SIDEKIQ_REDIS_URL=redis://localhost:6379/2`)
- Create: `config/sidekiq.yml`, `config/initializers/sidekiq.rb`, `app/constraints/admin_constraint.rb`
- Test: `test/integration/sidekiq_web_test.rb`

**Interfaces:**
- Produces: adapter `:sidekiq` untuk development & production, `:test` untuk test; `AdminConstraint.matches?(request) -> Boolean` (true hanya untuk sesi admin yang valid); Sidekiq Web di `/sidekiq`.

- [ ] **Step 1: Tulis tes gagal** `test/integration/sidekiq_web_test.rb`: `GET /sidekiq` oleh tamu → 404; oleh customer (`sign_in_as`) → 404; oleh admin → 200 (admin dibuat dengan `User.create!(..., role: :admin)`).
- [ ] **Step 2: Jalankan** `bin/rails test test/integration/sidekiq_web_test.rb` → FAIL (rute tidak ada).
- [ ] **Step 3: Pasang gem** `sidekiq` (versi stabil terbaru, cek `bundle info sidekiq`) dan jalankan `bundle install`.
- [ ] **Step 4: Atur adapter.** `config.active_job.queue_adapter = :sidekiq` di `config/application.rb`; `:test` di `config/environments/test.rb`; hapus baris `queue_adapter = :solid_queue` dan `config.solid_queue.connects_to` di `production.rb`.
- [ ] **Step 5: `config/initializers/sidekiq.rb`** mengisi koneksi client dan server dari `ENV.fetch("SIDEKIQ_REDIS_URL", "redis://localhost:6379/2")`. `config/sidekiq.yml`: concurrency 3, antrean `default` dan `mailers` (cek nama antrean yang dipakai `deliver_later` di versi Rails ini).
- [ ] **Step 6: Implement `AdminConstraint`** di `app/constraints/admin_constraint.rb`: mencari sesi dengan cara yang sama seperti concern `Authentication` (cookie `session_id` bertanda tangan) dan mengembalikan true hanya jika `user.admin?`. Di `routes.rb`: `require "sidekiq/web"` dan `mount Sidekiq::Web => "/sidekiq", constraints: AdminConstraint`.
- [ ] **Step 7: Jalankan** tes Step 1 → PASS, lalu seluruh suite `bin/rails test` → hijau (adapter tes berubah dari `:async` ke `:test`; perbaiki tes lama yang bergantung pada job berjalan sendiri bila ada).
- [ ] **Step 8: Aktifkan service Redis** (blok yang dikomentari) di dua job `test` dan `system-test` pada `ci.yml`, dan `REDIS_URL`.
- [ ] **Step 9: Coba sendiri di development.** Terminal 1: `bin/rails server`. Terminal 2: `bundle exec sidekiq -C config/sidekiq.yml`. Di `bin/rails console`: `ExpireUnpaidOrdersJob.perform_later` → log worker menunjukkan job jalan; buka `/sidekiq` sebagai admin dan lihat halaman Busy/Processed. Matikan worker, enqueue lagi, lihat job menunggu di antrean, nyalakan worker, job terproses (inilah beda dengan `:async`).
- [ ] **Step 10: Commit** `feat: switch Active Job to Sidekiq on Redis`

> Catatan: sampai Task 6, `recurring.yml` belum aktif karena Solid Queue sudah tidak jadi adapter. Production masih template, jadi jeda ini diterima.

---

### Task 2: `Notifier` dan email transaksional (Tahap 2)

**Konsep untuk dipelajari:** Action Mailer, beda `deliver_now` vs `deliver_later`, argumen job dikirim sebagai GlobalID (bukan objek), mengapa job tidak boleh di-enqueue sebelum transaksi commit, mengapa gagal enqueue tidak boleh menggagalkan transisi, Mailpit sebagai inbox lokal.

**Files:**
- Create: `app/services/notifier.rb`, `app/mailers/order_mailer.rb`, `app/views/order_mailer/{order_created,payment_confirmed,payment_rejected,order_shipped}.{html,text}.erb`
- Modify: `app/models/order.rb` (`checkout`, `ship`), `app/models/payment.rb` (`confirm!`, `settle!`, `reject!`), `config/environments/development.rb`, `config/environments/production.rb`
- Test: `test/services/notifier_test.rb`, `test/mailers/order_mailer_test.rb`, `test/models/order_events_test.rb` (kelas `ActiveJob::TestCase`)

**Interfaces:**
- Produces: `Notifier.call(kind, record) -> nil` dengan `kind` Symbol; `Notifier::EMAIL_KINDS = %i[order_created payment_confirmed payment_rejected order_shipped]`. `OrderMailer.order_created(order)`, `.order_shipped(order)`, `.payment_confirmed(payment)`, `.payment_rejected(payment)` — masing-masing `to:` email pemilik pesanan, subjek bahasa Indonesia. `Notifier` meng-enqueue lewat `ActiveRecord.after_all_transactions_commit` dan membungkus seluruhnya dengan `rescue StandardError` yang hanya menulis `Rails.logger.error`.
- Titik pemanggilan: `Order.checkout` (hanya bila `order.persisted?`, setelah transaksi) → `:order_created`; `Order#ship` saat `save(context: :ship)` berhasil → `:order_shipped`; `Payment#confirm!` dan `Payment#settle!` → `:payment_confirmed`; `Payment#reject!` → `:payment_rejected`.

- [ ] **Step 1: Tes `Notifier`** (`ActiveJob::TestCase`): di dalam `Order.transaction do … end` yang memanggil `Notifier.call(:order_created, order)` → `assert_no_enqueued_jobs` sebelum blok berakhir, lalu `assert_enqueued_jobs 1, only: ActionMailer::MailDeliveryJob` setelahnya. Tes kedua (**Review Focus 1**): stub `OrderMailer.order_created` agar melempar `StandardError`; `Notifier.call` tidak melempar. Tes ketiga: `Payment#confirm!` dengan enqueue yang gagal tetap menghasilkan `payment.confirmed?` dan `order.paid?`.
- [ ] **Step 2: Tes mailer** (`ActionMailer::TestCase`) untuk keempat email: penerima, subjek mengandung nomor invoice, badan mengandung total dan nama penerima; email `order_shipped` memuat kurir + nomor resi; email `payment_rejected` memuat alasan (`payment.note`). Satu tes: `recipient_name` berisi `<script>` ter-escape di versi HTML.
- [ ] **Step 3: Tes titik pemanggilan** di `test/models/order_events_test.rb` dengan `assert_enqueued_jobs 1, only: ActionMailer::MailDeliveryJob` untuk: checkout sukses, checkout gagal stok (0 job), `ship`, `ship` tanpa kurir (0 job), `confirm!`, `settle!`, `reject!`. Jalankan semua → FAIL.
- [ ] **Step 4: Implement `Notifier`, `OrderMailer`, dan view** (teks Indonesia; salin gaya `passwords_mailer`: versi html + text). Mailer memberi nilai `@order`/`@payment` untuk view.
- [ ] **Step 5: Pasang pemanggilan** di lima titik di atas (satu baris `Notifier.call(...)` di akhir method).
- [ ] **Step 6: Konfigurasi development.** Jalankan Mailpit: `docker run -d --name mailpit-dev -p 8025:8025 -p 1025:1025 axllent/mailpit`. Di `development.rb`: `delivery_method = :smtp`, `smtp_settings = { address: "localhost", port: 1025 }`, dan `raise_delivery_errors = true` (supaya kegagalan terlihat di Task 5).
- [ ] **Step 7: Bentuk konfigurasi production** (tanpa penyedia sungguhan): `smtp_settings` dari `Rails.application.credentials.dig(:smtp, ...)` dan `default_url_options` host dari `ENV["APP_HOST"]`. Tidak ada tes; dokumentasikan variabel yang dibutuhkan di komentar.
- [ ] **Step 8: Jalankan** tes Step 1–3 → PASS; seluruh suite hijau.
- [ ] **Step 9: Coba sendiri.** Dengan worker menyala, buat pesanan lalu buka `http://localhost:8025`; konfirmasi pembayaran sebagai admin dan lihat email kedua. Matikan worker, buat pesanan: email menunggu di antrean `mailers`/`default` di `/sidekiq`; nyalakan worker, email masuk.
- [ ] **Step 10: Commit** `feat: add OrderMailer and Notifier with after-commit enqueue`

---

### Task 3: Model `Notification` dan `NotificationJob` (Tahap 3, sisi data)

**Konsep untuk dipelajari:** relasi polimorfik, indeks unik sebagai penjaga idempotensi (job bisa jalan dua kali), kenapa penerima ditentukan di job dan bukan di pemanggil.

**Files:**
- Create: migrasi `create_notifications`, `app/models/notification.rb`, `app/jobs/notification_job.rb`
- Modify: `app/models/user.rb`, `app/services/notifier.rb`, `app/models/return_request.rb`, `app/controllers/payments_controller.rb`, `app/controllers/return_requests_controller.rb`, `app/controllers/admin/refunds_controller.rb`, `app/services/payment_event_processor.rb`
- Test: `test/models/notification_test.rb`, `test/jobs/notification_job_test.rb`, tambah di `test/models/order_events_test.rb`

**Interfaces:**
- Tabel `notifications`: `user_id` (FK, null: false), `kind` string (null: false), `notifiable` polimorfik (null: false), `read_at` datetime; indeks unik `[user_id, kind, notifiable_type, notifiable_id]` dan indeks `[user_id, read_at]`.
- `Notification::KINDS` (semua kind di tabel di bawah); `validates :kind, inclusion: { in: KINDS }`; `scope :unread`; `scope :recent` (terbaru dulu); `#read? -> Boolean`; `#mark_read! -> Notification` (idempoten); `Notification.recipients_for(kind, record) -> Array<User>`.
- `User has_many :notifications, dependent: :destroy`.
- `NotificationJob#perform(kind, record)` (kind String, record via GlobalID): `Notification.recipients_for(...)` lalu `find_or_create_by!` per penerima; `RecordNotUnique` ditangani sebagai sukses.
- `Notifier.call` kini juga meng-enqueue `NotificationJob.perform_later(kind.to_s, record)` untuk semua kind.

| kind | record | penerima | email |
|---|---|---|---|
| order_created, order_shipped | Order | pemilik pesanan | ya |
| payment_confirmed, payment_rejected | Payment | pemilik pesanan | ya |
| payment_submitted | Payment | semua admin | tidak |
| return_submitted | ReturnRequest | semua admin | tidak |
| return_approved, return_rejected, return_accepted, return_item_rejected, return_not_received | ReturnRequest | `return_request.user` | tidak |
| refund_succeeded | Refund | pemilik pesanan refund | tidak |

(Email untuk kind retur/refund sengaja ditunda; hanya in-app.)

Titik pemanggilan baru: `PaymentsController#create` setelah `payment.save` → `:payment_submitted`; `ReturnRequestsController#create` setelah `save` → `:return_submitted`; `ReturnRequest#approve/reject/accept/reject_item/mark_not_received` → kind masing-masing (di akhir blok transisi yang sukses); refund menjadi `succeeded` di `PaymentEventProcessor.settle_refund` (hanya `status == :succeeded`) dan `Admin::RefundsController` baris `update!(status: :succeeded …)` → `:refund_succeeded`.

- [ ] **Step 1: Tes** (`notification_test.rb`): kind tidak dikenal tidak valid; `unread`/`read?`/`mark_read!`; `recipients_for(:payment_submitted, payment)` mengembalikan semua admin dan bukan customer; `recipients_for(:payment_confirmed, payment)` hanya pemilik pesanan.
- [ ] **Step 2: Tes job** (**Review Focus 2**): `NotificationJob.perform_now("payment_confirmed", payment)` dua kali → `Notification.count == 1`; tiga admin → tiga notifikasi untuk `payment_submitted`.
- [ ] **Step 3: Tes titik pemanggilan** di `order_events_test.rb`: satu `assert_enqueued_with(job: NotificationJob, args: [kind, record])` per titik baru, termasuk `Notifier` kini meng-enqueue `NotificationJob` dan mailer untuk `confirm!` (2 job). Jalankan → FAIL.
- [ ] **Step 4: Migrasi dan model** (`bin/rails g migration`, tulis sendiri kolom dan indeks di atas), `NotificationJob`, ubah `Notifier`, tambah `has_many` di `User`.
- [ ] **Step 5: Pasang pemanggilan baru** di titik-titik di atas.
- [ ] **Step 6: Jalankan** `bin/rails db:migrate` dan seluruh suite → hijau.
- [ ] **Step 7: Lihat hasilnya** di `bin/rails console` setelah mengonfirmasi pembayaran dengan worker menyala: `Notification.last`.
- [ ] **Step 8: Commit** `feat: add Notification model and NotificationJob`

---

### Task 4: Lonceng, daftar, tandai dibaca, realtime (Tahap 3, sisi tampilan)

**Konsep untuk dipelajari:** `turbo_stream_from` dengan nama stream bertanda tangan (kenapa pengguna lain tidak bisa berlangganan), `broadcast_replace_to`, otorisasi lewat scope `Current.user.notifications`.

**Files:**
- Create: `app/controllers/notifications_controller.rb`, `app/helpers/notifications_helper.rb`, `app/views/notifications/{index,_notification,_bell}.html.erb`
- Modify: `config/routes.rb`, `app/models/notification.rb`, `app/views/shared/_navbar.html.erb`, `config/cable.yml`
- Test: `test/controllers/notifications_controller_test.rb`, tambah di `test/models/notification_test.rb`

**Interfaces:**
- Rute: `resources :notifications, only: :index do member { patch :read }; collection { patch :read_all } end`. `read` menandai dibaca lalu redirect ke tujuan notifikasi; `read_all` menandai semua milik `Current.user`. Semua butuh login; selalu lewat `Current.user.notifications`.
- `notification_text(notification) -> String` dan `notification_target_path(notification) -> String` di `NotificationsHelper` (pesan Indonesia per kind; tujuan: pesanan customer, `admin_order_path`/`admin_return_requests_path` untuk admin).
- `Notification` `after_create_commit` menyiarkan `broadcast_replace_to [user, :notifications], target: "notification_bell", partial: "notifications/bell", locals: { user: user }` (dengan `rescue` + log seperti `Message#broadcast_to_conversation`).
- Navbar: `turbo_stream_from Current.user, :notifications` dan `<span id="notification_bell">` berisi `_bell` (ikon + badge jumlah belum dibaca, tautan ke `notifications_path`) untuk pengguna yang login.
- Production: adapter ActionCable `redis` dengan `url: ENV["REDIS_URL"]` dan `channel_prefix`, menggantikan `solid_cable`.

- [ ] **Step 1: Tes controller:** tamu → redirect login; `index` hanya menampilkan notifikasi milik sendiri, paginasi Kaminari 20 per halaman; `read` menandai dibaca dan redirect ke tujuan; **(Review Focus 3)** `PATCH read` terhadap notifikasi pengguna lain → 404 dan `read_at` milik lain tetap `nil`; `read_all` tidak menyentuh notifikasi pengguna lain.
- [ ] **Step 2: Tes realtime:** `include Turbo::Broadcastable::TestHelper` lalu `assert_turbo_stream_broadcasts [user, :notifications]` saat `Notification.create!`; tidak ada siaran ke stream pengguna lain. Jalankan → FAIL.
- [ ] **Step 3: Implement** rute, controller, helper, view, siaran, dan perubahan navbar. Bell juga ditampilkan untuk admin di navbar publik; di layout admin tambahkan tautan serupa bila ada tempat yang wajar (keputusan pelaksana).
- [ ] **Step 4: Ganti adapter** production di `cable.yml` ke Redis.
- [ ] **Step 5: Jalankan** tes Step 1–2 → PASS; suite hijau.
- [ ] **Step 6: Coba sendiri** dengan dua jendela peramban (customer dan admin): customer unggah bukti bayar → badge admin naik tanpa reload; admin konfirmasi → badge customer naik tanpa reload.
- [ ] **Step 7: Commit** `feat: in-app notifications with realtime bell`

---

### Task 5: Retry dan kegagalan (Tahap 4)

**Konsep untuk dipelajari:** `retry_on` vs `discard_on`, backoff `:polynomially_longer`, beda retry Active Job (di level kelas job) dan retry Sidekiq (di level worker, default banyak), at-least-once delivery (kenapa email tetap bisa terkirim dua kali bila SMTP time-out setelah server menerima), dead set, dan membaca kegagalan di `/sidekiq`.

**Files:**
- Create: `config/initializers/mail_delivery.rb`
- Modify: `app/jobs/application_job.rb`, `config/initializers/sidekiq.rb`
- Test: `test/jobs/notification_job_test.rb`, `test/mailers/order_mailer_delivery_test.rb`

**Interfaces:**
- `ApplicationJob`: `discard_on ActiveJob::DeserializationError` (aktifkan baris yang dikomentari).
- `ActionMailer::MailDeliveryJob`: `retry_on` untuk `Net::OpenTimeout`, `Net::ReadTimeout`, `Errno::ECONNREFUSED`, `Net::SMTPServerBusy` dengan `wait: :polynomially_longer, attempts: 5`; `discard_on ActiveJob::DeserializationError`. Dipasang di initializer lewat `ActiveSupport.on_load(:action_mailer)`.
- Kebijakan retry Sidekiq untuk job Active Job diset kecil (target 3) lewat opsi default Sidekiq; **verifikasi nama API pada versi Sidekiq terpasang** sebelum memakainya.

- [ ] **Step 1: Tes** (**Review Focus 4**): `NotificationJob` untuk `payment` yang sudah dihapus (hapus record setelah enqueue, lalu `perform_enqueued_jobs`) tidak melempar dan tidak membuat notifikasi; sama untuk `deliver_later` email.
- [ ] **Step 2: Tes retry email:** stub pengiriman agar selalu melempar `Net::OpenTimeout`; setelah `perform_enqueued_jobs` penghitung percobaan stub bernilai 5 lalu galat diteruskan. Tes kedua: stub gagal dua kali lalu berhasil → tepat satu email terkirim (`ActionMailer::Base.deliveries.size == 1`). Jalankan → FAIL.
- [ ] **Step 3: Implement** `discard_on`, initializer `mail_delivery.rb`, dan opsi retry Sidekiq.
- [ ] **Step 4: Jalankan** tes → PASS; suite hijau.
- [ ] **Step 5: Latihan kegagalan nyata.** Hentikan Mailpit (`docker stop mailpit-dev`), konfirmasi pembayaran: lihat di `/sidekiq` tab Retries (percobaan dan waktu berikutnya), lalu `docker start mailpit-dev` dan lihat email masuk setelah retry. Lalu paksa galat lain (mis. `raise "boom"` sementara di `OrderMailer#order_shipped`), lihat job masuk Retries lalu Dead, perbaiki kodenya, dan jalankan ulang dari Dead.
- [ ] **Step 6: Tulis catatan** 3–5 baris di komentar `application_job.rb`: galat mana yang di-retry, mana yang dibuang, dan bahwa email adalah at-least-once.
- [ ] **Step 7: Commit** `feat: retry policy for mail delivery and discard stale jobs`

---

### Task 6: Jadwal dengan `sidekiq-cron` dan pembuangan Solid Queue (Tahap 5, bagian 1)

**Konsep untuk dipelajari:** ekspresi cron, apa yang terjadi bila beberapa proses worker menjalankan jadwal yang sama (sidekiq-cron mencegah duplikat lewat Redis), memuat jadwal saat worker start, dan cara memicu job terjadwal manual di development.

**Files:**
- Create: `config/schedule.yml`, `test/config/schedule_test.rb`
- Modify: `Gemfile`, `config/initializers/sidekiq.rb`, `config/puma.rb`, `config/deploy.yml`
- Hapus: `config/recurring.yml`, `config/queue.yml`; gem `solid_queue` dan `solid_cable` dari `Gemfile`

**Interfaces:**
- `config/schedule.yml`: tiga entri dengan `class`, `cron`, `active_job: true`, setara jadwal lama — `ExpireUnpaidOrdersJob` tiap 15 menit, `AutoCompleteShippedOrdersJob` tiap jam, `ExpireReturnRequestsJob` tiap jam. Entri `clear_solid_queue_finished_jobs` dihapus (Sidekiq tidak menyimpan job selesai).
- Initializer memuat jadwal di proses server Sidekiq **hanya** bila `Rails.env.production?`.

- [ ] **Step 1: Tes** `test/config/schedule_test.rb`: file YAML terbaca; tiap `class` dapat di-`constantize` dan turunan `ApplicationJob`; tiap ekspresi cron valid (`Fugit.parse_cron`, tersedia lewat dependensi sidekiq-cron); ketiga nama job lama ada. Jalankan → FAIL.
- [ ] **Step 2: Pasang** gem `sidekiq-cron`; tulis `schedule.yml` dan pemuatannya.
- [ ] **Step 3: Buang Solid Queue/Cable.** Hapus gem, `recurring.yml`, `queue.yml`, baris `plugin :solid_queue …` di `puma.rb`, `SOLID_QUEUE_IN_PUMA` di `deploy.yml`. **Jangan** menyentuh `db/queue_migrate`, `db/cable_migrate`, atau bagian `queue:`/`cable:` di `database.yml`.
- [ ] **Step 4: Bentuk deploy** di `config/deploy.yml` (komentar/template, tidak dijalankan): accessory Redis dengan persistensi dan kebijakan `noeviction`, dan role server terpisah yang menjalankan `bundle exec sidekiq -C config/sidekiq.yml`.
- [ ] **Step 5: Jalankan** `bundle install`, tes Step 1 → PASS, suite hijau, dan `bin/rails runner 'puts Rails.application.eager_load!'` tanpa galat konstanta.
- [ ] **Step 6: Coba sendiri.** Jadwal tidak aktif di development, jadi di console development panggil `Sidekiq::Cron::Job.load_from_hash(YAML.load_file("config/schedule.yml"))`, lihat tiga jadwal di tab Cron `/sidekiq`, tekan "Enqueue Now" pada salah satu.
- [ ] **Step 7: Commit** `feat: schedule recurring jobs with sidekiq-cron and drop Solid Queue`

---

### Task 7: Pengingat belum bayar dan notifikasi batal otomatis (Tahap 5, bagian 2)

**Konsep untuk dipelajari:** menandai pekerjaan yang sudah dilakukan (`reminded_at`) supaya job terjadwal idempoten, memeriksa ulang kondisi setelah mengunci baris (pola yang sama dengan `cancel_if_expired`), dan jendela waktu antara "perlu diingatkan" dan "sudah kedaluwarsa".

**Files:**
- Create: migrasi `add_reminded_at_to_orders`, `app/jobs/send_unpaid_reminders_job.rb`, view email `unpaid_reminder` dan `order_auto_canceled`
- Modify: `app/models/order.rb`, `app/mailers/order_mailer.rb`, `app/services/notifier.rb` (`EMAIL_KINDS`), `app/models/notification.rb` (`KINDS`), `config/initializers/payment.rb`, `config/schedule.yml`, `app/helpers/notifications_helper.rb`
- Test: `test/jobs/send_unpaid_reminders_job_test.rb`, tambah di `test/models/order_test.rb` dan `test/models/order_events_test.rb`

**Interfaces:**
- `Rails.configuration.x.payment.reminder_hours_before = ENV.fetch("PAYMENT_REMINDER_HOURS_BEFORE", "2").to_i`.
- Kolom `orders.reminded_at` (datetime, boleh nil).
- `Order.needs_payment_reminder` (scope): `pending`, `reminded_at` nil, tidak ada payment `submitted` (pola `expired_unpaid`), `created_at` berada dalam jendela: sudah lewat `deadline_hours - reminder_hours_before` jam, tetapi belum lewat `deadline_hours`.
- `Order#send_payment_reminder -> Boolean`: `with_lock`, periksa ulang `Order.needs_payment_reminder.exists?(id: id)`, set `reminded_at: Time.current`, `Notifier.call(:unpaid_reminder, self)`; false bila tidak memenuhi syarat.
- `SendUnpaidRemindersJob#perform` (tanpa argumen): `find_each` dengan `rescue` + log per pesanan, seperti `ExpireUnpaidOrdersJob`.
- Kind baru: `unpaid_reminder` (Order, pemilik, email) dan `order_auto_canceled` (Order, pemilik, email). `Order#cancel_if_expired` memanggil `Notifier.call(:order_auto_canceled, self)` hanya bila pesanan benar-benar menjadi `canceled`. Entri jadwal baru `SendUnpaidRemindersJob` tiap 15 menit. Pelaksana menjaga `reminder_hours_before >= deadline_hours` agar tidak menghasilkan jendela terbalik (anggap tidak ada pengingat).

- [ ] **Step 1: Tes scope dan job** (**Review Focus 5**): pesanan dalam jendela → diingatkan; terlalu baru → tidak; sudah lewat deadline → tidak; `paid`/`canceled` → tidak; punya payment `submitted` → tidak; `reminded_at` terisi → tidak. Menjalankan job dua kali menghasilkan tepat satu `NotificationJob` dan satu email. Tes `cancel_if_expired`: pesanan kedaluwarsa menghasilkan `:order_auto_canceled`; pesanan yang ternyata baru mengunggah bukti bayar (tidak dibatalkan) tidak.
- [ ] **Step 2: Jalankan** → FAIL.
- [ ] **Step 3: Migrasi, konfigurasi, scope, `send_payment_reminder`, job, mailer, view, dan teks notifikasi** sesuai Interfaces.
- [ ] **Step 4: Tambah entri jadwal** dan perluas tes `schedule_test.rb` agar mencakup job baru.
- [ ] **Step 5: Jalankan** `bin/rails db:migrate`, seluruh suite, dan `bin/rubocop` → hijau.
- [ ] **Step 6: Coba sendiri:** buat pesanan di development, ubah `created_at` lewat console agar masuk jendela, jalankan `SendUnpaidRemindersJob.perform_later`; lihat email di Mailpit dan lonceng bertambah; jalankan lagi — tidak ada yang baru.
- [ ] **Step 7: Commit** `feat: unpaid order reminder and auto-cancel notification`

---

## Self-review
- **Cakupan spec:** Sidekiq di semua environment, Web UI admin-only, CI Redis (Task 1); email empat jenis, Mailpit, bentuk SMTP production (2); `Notification`, lonceng, daftar, realtime, ActionCable Redis (3–4); retry/discard/idempotensi/dead set (3, 5); `sidekiq-cron`, tiga job lama, pengingat, `reminded_at` (6–7); penghapusan Solid Queue tanpa menyentuh database (6); event admin in-app (3); notifikasi batal otomatis (7). Bagian "deploy.yml" dari Tahap 1 spec digeser ke Task 6 agar file itu disentuh sekali.
- **Panggilan di luar spec (tandai saat review):** email untuk event retur/refund ditunda (in-app saja); kebijakan retry Sidekiq kecil; antrean `mailers`; `SIDEKIQ_REDIS_URL` terpisah.
- **Anti-tujuan:** ganda (Task 3, 7), transisi tidak ikut gagal (Task 2), enqueue sebelum commit (Task 2), akses silang notifikasi (Task 4), Web UI publik (Task 1), XSS email (Task 2), jadwal ganda (Task 6, 7), beda dev/prod (Task 1, 6).
