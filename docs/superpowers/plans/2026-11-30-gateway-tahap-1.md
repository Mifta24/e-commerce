# Gateway Tiruan Tahap 1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Pelanggan bisa membayar pesanan lewat gateway tiruan; pesanan menjadi `paid` hanya lewat callback HTTP bertanda tangan HMAC yang diverifikasi penerima.

**Architecture:** Lapisan adapter `Gateway` (antarmuka yang nanti diganti `Gateway::Midtrans`) dengan satu implementasi `Gateway::Fake`. "Vendor" tiruan hidup di namespace `FakeGateway` (tabel tagihan sendiri, halaman bayar, job pengirim callback, penanda tangan HMAC). Penerima callback `Webhooks::PaymentsController` hanya mengenal `Gateway.current` dan event internal yang sudah dinormalisasi.

**Tech Stack:** Rails 8.1.4, PostgreSQL, Solid Queue/ActiveJob, Minitest 6.1 (tanpa `minitest/mock`, jadi tidak ada `stub`), Ruby 3.2.

**Spec:** `docs/superpowers/specs/2026-11-30-payment-gateway-design.md` (bagian 5.1, 5.2, 5.5, 5.6 baris "Bayar sukses", 5.7 sisi pelanggan). Idempotensi formal (`webhook_events`), gagal/kedaluwarsa, pembatalan, dan refund adalah tahap 2 sampai 5, bukan rencana ini.

## Global Constraints

- Teks UI dan komentar kode berbahasa Indonesia; identifier kelas/method berbahasa Inggris seperti di spec. Jumlah uang integer rupiah.
- Header tanda tangan: `X-Gateway-Signature: t=<unix_ts>,v1=<hex>`, `v1 = HMAC-SHA256(secret, "#{t}.#{raw_body}")`. Bandingkan dengan `ActiveSupport::SecurityUtils.secure_compare`. Tolak timestamp lebih dari 5 menit di belakang atau di depan. Body yang ditandatangani adalah `request.raw_post`.
- Secret dari `ENV["GATEWAY_WEBHOOK_SECRET"]`; URL callback dari `ENV["GATEWAY_WEBHOOK_URL"]` (default `http://localhost:3000/webhooks/payments`).
- Event internal: `payment.paid`, `payment.failed`, `payment.expired`, `refund.succeeded`, `refund.failed`. Tahap ini hanya menerapkan `payment.paid`.
- Gateway tiruan dan tombol "Bayar online" tidak tersedia di production selama provider = `:fake`.
- Transfer manual, `Order#checkout`, `#cancel`, `#cancel_if_expired`, `ExpireUnpaidOrdersJob` tidak boleh berubah perilakunya.
- Baseline suite saat rencana ini ditulis: `bin/rails test` = 87 runs, 4 failures, 32 errors, semuanya di tes lama untuk Addresses, Carts, Categories, Home, Passwords, Products, Sessions. Jangan diperbaiki dan jangan ditambah: setelah tiap tugas, angka failure/error harus tetap 4 dan 32.
- Kerjakan di branch baru `feat/gateway-tiruan`. Tiap commit mengikuti aturan atribusi sesi.

## Review Focus

1. Body callback diubah satu byte setelah ditandatangani → 401 dan tidak ada data berubah (Tugas 6).
2. Callback `payment.paid` yang sama datang dua kali → keduanya 200, pesanan `paid` tepat sekali (Tugas 6).
3. Callback valid untuk `external_id` yang tidak dikenal, dan JSON rusak dengan tanda tangan valid → 200 diabaikan dan 400, tanpa 500 (Tugas 6).
4. Pelanggan menekan "Bayar online" dua kali → hanya satu `Payment` aktif, tanpa error 500 (Tugas 7).
5. Callback `payment.paid` untuk pesanan yang sudah `canceled` → diabaikan, pesanan tetap `canceled` (Tugas 6). Celah uang masuk ini ditutup tahap 4 dan 5.

## Peta file

| File | Tanggung jawab |
|---|---|
| `db/migrate/*_add_gateway_fields_to_payments.rb` | kolom gateway di `payments`, indeks aktif diperluas |
| `db/migrate/*_create_fake_gateway_charges.rb` | tabel tagihan milik gateway tiruan |
| `app/models/payment.rb` | enum `channel`, status baru, validasi bersyarat, `settle!`, `start_gateway_payment!` |
| `app/models/fake_gateway.rb` | namespace, `table_name_prefix`, `FakeGateway.transport` (jahitan HTTP untuk tes) |
| `app/models/fake_gateway/charge.rb` | tagihan tiruan |
| `app/services/fake_gateway/signature.rb` | `sign` dan `verify!` HMAC |
| `app/services/fake_gateway/webhook_request.rb` | membangun body + header callback bertanda tangan |
| `app/jobs/fake_gateway/deliver_webhook_job.rb` | POST callback + retry |
| `app/controllers/fake_gateway/charges_controller.rb`, `app/views/fake_gateway/charges/show.html.erb` | halaman bayar tiruan |
| `app/services/gateway.rb`, `gateway/{event,charge,error,invalid_signature,invalid_payload,fake}.rb` | adapter |
| `app/services/payment_event_processor.rb` | menerapkan event internal ke pembayaran dan pesanan |
| `app/controllers/webhooks/payments_controller.rb` | penerima callback |
| `app/controllers/online_payments_controller.rb` | memulai pembayaran online |
| `config/initializers/gateway.rb`, `config/routes.rb` | konfigurasi dan route |
| `app/views/orders/_payment.html.erb`, `app/views/admin/orders/show.html.erb`, `app/helpers/orders_helper.rb` | tampilan |

---

### Tugas 1: Payment mengenal pembayaran gateway

**Konsep:** pembayaran gateway tidak punya bukti transfer dan pengirim, jadi validasi harus bersyarat; dan indeks "satu pembayaran aktif per pesanan" harus ikut menjaga status `waiting`.

**Files:**
- Create: `db/migrate/<ts>_add_gateway_fields_to_payments.rb`
- Modify: `app/models/payment.rb`, `app/helpers/orders_helper.rb:13-17`, `app/views/admin/orders/show.html.erb:95-98`
- Test: `test/models/payment_test.rb`, `test/helpers/orders_helper_test.rb`, `test/controllers/admin/orders_controller_test.rb` (baru; contoh login admin ikuti `test/controllers/admin/customers_controller_test.rb`)

**Interfaces:**
- Produces: `Payment#channel` enum `{ manual: 0, gateway: 1 }` (default `manual`); `Payment#status` enum menjadi `{ submitted: 0, confirmed: 1, rejected: 2, waiting: 3, failed: 4, expired: 5, canceled: 6 }`; kolom `external_id` (string, unik bila terisi), `pay_url`, `failure_reason`, `paid_at`; `Payment#settle!(at: Time.current) -> true` (transaksi: pembayaran `confirmed` + `paid_at`, pesanan `paid`).
- Nama `channel` sengaja dipilih karena `method` bentrok dengan `Object#method` di Active Record.

- [ ] **Step 1: Tulis tes gagal** di `test/models/payment_test.rb` (setup membuat user, produk, pesanan `:pending` lewat `buat_pesanan`):
  - `"pembayaran gateway valid tanpa bukti dan pengirim"`: `Payment.new(order:, channel: :gateway, status: :waiting, amount: 10_000)` → `valid?`.
  - `"pembayaran manual tetap wajib bukti dan pengirim"`: `Payment.new(order:, amount: 10_000)` → tidak valid, error pada `:proof` dan `:sender_name`.
  - `"dua pembayaran waiting untuk satu pesanan ditolak database"`: buat satu `waiting`, `assert_raises(ActiveRecord::RecordNotUnique)` untuk yang kedua (pakai `save!(validate: false)` atau `insert`).
  - `"settle! mengonfirmasi pembayaran dan melunasi pesanan"`: `payment.settle!` → `payment.reload.confirmed?`, `paid_at` terisi, `order.reload.paid?`.
  - `"external_id unik"`: dua pembayaran dengan `external_id` sama → `RecordNotUnique`; dua dengan `external_id` nil → boleh.
  Di `test/helpers/orders_helper_test.rb`: `"payment_status_badge tidak error untuk semua status"` (loop `Payment.statuses.keys`, `include OrdersHelper`). Di tes admin: `"admin melihat pembayaran gateway tanpa error"` (GET `admin_order_path`, `assert_response :success`, `assert_select` teks "Bayar online").

- [ ] **Step 2: Jalankan** `bin/rails test test/models/payment_test.rb test/helpers/orders_helper_test.rb test/controllers/admin/orders_controller_test.rb` → FAIL.

- [ ] **Step 3: Migrasi.** Satu file: tambah kolom `channel` (integer, default 0, null false), `external_id`, `pay_url`, `failure_reason` (string), `paid_at` (datetime); indeks unik `external_id` dengan `where: "external_id IS NOT NULL"`; `change_column_null` menjadi `true` untuk `sender_name` dan `sender_bank` (saat ini `null: false`, gateway tidak punya keduanya); hapus lalu buat ulang `index_payments_one_active_per_order` dengan `where: "status IN (0, 1, 3)"`. Buat `reversible`/`up`+`down` agar bisa di-rollback. Jalankan `bin/rails db:migrate` dan periksa `db/schema.rb`.

- [ ] **Step 4: Implementasi** di `app/models/payment.rb`: enum `channel` dan status baru; `validates :sender_name, presence: true, if: :manual?`; `sender_bank` dan `proof` juga hanya untuk `manual?`; `settle!` seperti pola `confirm!`. Di `OrdersHelper::PAYMENT_STATUS` tambah `waiting` "Menunggu pembayaran" (warning), `failed` "Gagal" (danger), `expired` "Kedaluwarsa" (secondary), `canceled` "Dibatalkan" (secondary). Di view admin, baris "Pengirim … Dikirim" hanya untuk `payment.manual?`; untuk gateway tampilkan "Bayar online" dan `payment.external_id`.

- [ ] **Step 5: Jalankan** perintah Step 2 → PASS; jalankan `bin/rails test` → tetap 4 failures, 32 errors.

- [ ] **Step 6: Commit** `feat: payment mengenal channel gateway dan status waiting/failed/expired/canceled`.

---

### Tugas 2: Tanda tangan HMAC dan konfigurasi gateway

**Konsep:** tanda tangan membuktikan dua hal: pengirim tahu secret (keaslian) dan body tidak berubah (integritas); timestamp mencegah rekaman callback lama diputar ulang.

**Files:**
- Create: `app/services/fake_gateway/signature.rb`, `app/models/fake_gateway.rb` (isi minimal: modul kosong dulu), `app/services/gateway/invalid_signature.rb`, `app/services/gateway/error.rb`, `app/services/gateway.rb` (modul kosong dulu), `config/initializers/gateway.rb`
- Test: `test/services/fake_gateway/signature_test.rb`

**Interfaces:**
- Produces: `FakeGateway::Signature.sign(body, secret:, timestamp: Time.current.to_i) -> String` (`"t=…,v1=…"`); `FakeGateway::Signature.verify!(body, header, secret:, now: Time.current) -> true`, melempar `Gateway::InvalidSignature` (turunan `Gateway::Error < StandardError`). `Rails.configuration.x.gateway` dengan `provider` (`:fake`), `webhook_secret`, `webhook_url`.

- [ ] **Step 1: Tulis tes gagal** (`ActiveSupport::TestCase`, secret `"rahasia"`, `now = Time.utc(2026, 11, 30, 12, 0, 0)`):
  - `verify!` menerima hasil `sign` dengan timestamp `now.to_i`.
  - ditolak: body diubah; secret berbeda; header `nil`/kosong/tanpa `v1`; header dengan `t` bukan angka; timestamp `now - 301.seconds`; timestamp `now + 301.seconds`; secret kosong (`nil` dan `""`) baik saat `sign` maupun `verify!`.
  - diterima di batas: timestamp `now - 299.seconds`.

- [ ] **Step 2: Jalankan** `bin/rails test test/services/fake_gateway/signature_test.rb` → FAIL.

- [ ] **Step 3: Implementasi** `Signature` seperti signature di atas; `OpenSSL::HMAC.hexdigest("SHA256", …)`, perbandingan `secure_compare`; parse header dengan memecah `,` dan `=`. Initializer mengikuti gaya `config/initializers/payment.rb`: `provider` dari `ENV["GATEWAY_PROVIDER"]` (default `"fake"`, jadi simbol), `webhook_secret` default `"dev-only-secret"` di luar production dan `ENV["GATEWAY_WEBHOOK_SECRET"]` apa adanya (boleh nil) di production, `webhook_url` seperti di Global Constraints.

- [ ] **Step 4: Jalankan** tes Step 1 → PASS; `bin/rails zeitwerk:check` → "All is good!".

- [ ] **Step 5: Commit** `feat: penanda tangan HMAC callback dan konfigurasi gateway`.

---

### Tugas 3: Tagihan tiruan, pembangun callback, dan job pengirim

**Konsep:** gateway mengirim callback dari luar request pelanggan, dan wajib mencoba lagi bila penerima gagal ("at-least-once delivery"). Event id dibuat deterministik supaya pengiriman ulang membawa id yang sama, kunci idempotensi di tahap 2.

**Files:**
- Create: `db/migrate/<ts>_create_fake_gateway_charges.rb`, `app/models/fake_gateway/charge.rb`, `app/services/fake_gateway/webhook_request.rb`, `app/jobs/fake_gateway/deliver_webhook_job.rb`, `app/services/fake_gateway/delivery_error.rb`
- Modify: `app/models/fake_gateway.rb`
- Test: `test/models/fake_gateway/charge_test.rb`, `test/services/fake_gateway/webhook_request_test.rb`, `test/jobs/fake_gateway/deliver_webhook_job_test.rb`

**Interfaces:**
- Consumes: `FakeGateway::Signature.sign` (Tugas 2), `Rails.configuration.x.gateway.webhook_secret/webhook_url`.
- Produces:
  - Tabel `fake_gateway_charges` (`external_id` string unik not null, `amount` integer not null, `status` integer default 0 not null, `return_url` string); `FakeGateway.table_name_prefix` = `"fake_gateway_"`.
  - `FakeGateway::Charge`: enum status `{ unpaid: 0, paid: 1, failed: 2, expired: 3, canceled: 4 }`; `external_id` terisi otomatis `"ch_#{SecureRandom.hex(8)}"` saat create; `pay! -> Boolean` (ubah `unpaid` jadi `paid`, `false` bila status lain).
  - `FakeGateway.transport` (`mattr_accessor`, default lambda `(url, body, headers) → Net::HTTP.post(URI(url), body, headers)`).
  - `FakeGateway::WebhookRequest.build(charge:, type:, now: Time.current) -> Data(body:, headers:)`. Body JSON: `{"id":"evt_<external_id>_<type>","type":type,"created_at":now.iso8601,"data":{"charge_id":external_id,"amount":amount}}`. Header: `"Content-Type" => "application/json"`, `"X-Gateway-Signature"` dari `Signature.sign(body, secret:, timestamp: now.to_i)`.
  - `FakeGateway::DeliverWebhookJob#perform(charge_id, type)` (queue default); `FakeGateway::DeliveryError < StandardError`.

- [ ] **Step 1: Tulis tes gagal.**
  - Charge: `external_id` terisi dan berawalan `"ch_"`; `pay!` mengembalikan `true` lalu `false` pada panggilan kedua, status `paid`.
  - WebhookRequest: body JSON ter-parse dengan `id == "evt_#{charge.external_id}_payment.paid"`, `type`, `data.charge_id`, `data.amount`; `Signature.verify!(request.body, request.headers["X-Gateway-Signature"], secret: …)` lolos; dua `build` dengan `now` berbeda menghasilkan `id` sama.
  - Job (`ActiveJob::TestCase`; di `setup` simpan `FakeGateway.transport` lama dan ganti dengan lambda yang merekam argumen dan mengembalikan `Net::HTTPOK.new("1.1", "200", "OK")`; di `teardown` kembalikan): sukses → satu panggilan ke `Rails.configuration.x.gateway.webhook_url` dengan header tertanda tangan valid; balasan `Net::HTTPInternalServerError.new("1.1", "500", "Error")` → setelah `perform_now`, `assert_enqueued_with(job: FakeGateway::DeliverWebhookJob)` (retry terjadwal, tidak melempar); transport yang melempar `Errno::ECONNREFUSED` → juga terjadwal ulang.

- [ ] **Step 2: Jalankan** ketiga file tes → FAIL.

- [ ] **Step 3: Implementasi** migrasi + model + builder + job. Job: `retry_on FakeGateway::DeliveryError, SystemCallError, SocketError, Net::OpenTimeout, Net::ReadTimeout, wait: :polynomially_longer, attempts: 5`; memanggil `FakeGateway.transport.call(url, request.body, request.headers)`; melempar `DeliveryError` bila balasan bukan `Net::HTTPSuccess`. Setiap percobaan membangun request baru (timestamp segar), jangan menyimpan hasil build.

- [ ] **Step 4: Jalankan** tes Step 1 → PASS; `bin/rails zeitwerk:check`; suite penuh tetap 4/32.

- [ ] **Step 5: Commit** `feat: tagihan tiruan, pembangun callback bertanda tangan, dan job pengirim`.

---

### Tugas 4: Halaman bayar gateway tiruan

**Files:**
- Create: `app/controllers/fake_gateway/charges_controller.rb`, `app/views/fake_gateway/charges/show.html.erb`
- Modify: `config/routes.rb`
- Test: `test/controllers/fake_gateway/charges_controller_test.rb`

**Interfaces:**
- Consumes: `FakeGateway::Charge#pay!`, `FakeGateway::DeliverWebhookJob` (Tugas 3).
- Produces: route `GET /fake_gateway/charges/:external_id` (helper `fake_gateway_charge_path(external_id)`) dan `PATCH` ke path yang sama, hanya terpasang bila `Rails.configuration.x.gateway.provider == :fake && !Rails.env.production?`. `PATCH` memanggil `pay!`; bila berhasil, `FakeGateway::DeliverWebhookJob.perform_later(charge.id, "payment.paid")`; selalu `redirect_to charge.return_url.presence || root_path`.

- [ ] **Step 1: Tulis tes gagal** (`ActionDispatch::IntegrationTest` + `include ActiveJob::TestHelper`):
  - `GET show` → 200, memuat jumlah dalam format `rupiah` dan tombol bayar untuk tagihan `unpaid`; tanpa login (halaman ini publik seperti halaman gateway asli).
  - `PATCH` pada tagihan `unpaid` → status `paid`, `assert_enqueued_with(job: FakeGateway::DeliverWebhookJob, args: [charge.id, "payment.paid"])`, redirect ke `return_url`.
  - `PATCH` kedua kalinya → tidak menambah job (`assert_no_enqueued_jobs` setelah menghitung ulang), tetap redirect.
  - `external_id` tidak dikenal → `assert_response :not_found`.

- [ ] **Step 2: Jalankan** `bin/rails test test/controllers/fake_gateway/charges_controller_test.rb` → FAIL.

- [ ] **Step 3: Implementasi.** Controller mewarisi `ApplicationController` dengan `allow_unauthenticated_access`; cari lewat `FakeGateway::Charge.find_by!(external_id: params[:external_id])`. View: judul "Gateway Pembayaran Tiruan (simulasi)", jumlah, status, dan satu tombol `button_to "Bayar berhasil (simulasi)"` bila `unpaid`. Beri catatan kecil di halaman bahwa ini simulasi untuk belajar.

- [ ] **Step 4: Jalankan** tes Step 1 → PASS; suite penuh tetap 4/32.

- [ ] **Step 5: Commit** `feat: halaman bayar gateway tiruan yang menjadwalkan callback`.

---

### Tugas 5: Adapter `Gateway` dan `Gateway::Fake`

**Konsep:** semua yang spesifik vendor (membuat tagihan, memverifikasi dan mengurai callback) berada di balik satu antarmuka; sisa aplikasi hanya melihat `Gateway::Event` dan `Gateway::Charge` yang sudah dinormalisasi. Inilah titik ganti ke gateway asli.

**Files:**
- Create: `app/services/gateway/event.rb`, `app/services/gateway/charge.rb`, `app/services/gateway/invalid_payload.rb`, `app/services/gateway/fake.rb`
- Modify: `app/services/gateway.rb`
- Test: `test/services/gateway_test.rb`, `test/services/gateway/fake_test.rb`

**Interfaces:**
- Consumes: `FakeGateway::Charge`, `FakeGateway::Signature`, `FakeGateway::WebhookRequest`, `fake_gateway_charge_path` (Tugas 4).
- Produces:
  - `Gateway.current -> Gateway::Fake` (untuk provider `:fake`; provider lain melempar `Gateway::Error`), `Gateway.available? -> Boolean` (`false` hanya bila provider `:fake` dan `Rails.env.production?`).
  - `Gateway::Charge = Data.define(:external_id, :pay_url)`; `Gateway::Event = Data.define(:event_id, :type, :payment_external_id, :refund_external_id, :occurred_at)`; `Gateway::InvalidPayload < Gateway::Error`.
  - `Gateway::Fake#create_charge(payment, return_url:) -> Gateway::Charge` (membuat `FakeGateway::Charge` dengan `amount: payment.amount`, `pay_url` = `fake_gateway_charge_path(external_id)` lewat `Rails.application.routes.url_helpers`).
  - `Gateway::Fake#parse_webhook(raw_body, headers) -> Gateway::Event`; `headers` cukup merespons `[]` dengan nama header (`"X-Gateway-Signature"`). Melempar `Gateway::InvalidSignature` atau `Gateway::InvalidPayload` (JSON rusak, atau tanpa `id`/`type`/`data.charge_id`).
  - `cancel_charge` dan `refund` belum dibuat (tahap 4 dan 5).

- [ ] **Step 1: Tulis tes gagal.**
  - `Gateway.current` bertipe `Gateway::Fake`; `Gateway.available?` bernilai `true` di test.
  - `create_charge`: mengembalikan `Gateway::Charge` dengan `pay_url == "/fake_gateway/charges/#{external_id}"`; `FakeGateway::Charge.find_by(external_id:)` ada, `unpaid`, `amount` sama, `return_url` sama.
  - `parse_webhook` dengan hasil `FakeGateway::WebhookRequest.build(...)` menghasilkan `Event` dengan `type == "payment.paid"`, `payment_external_id == charge.external_id`, `event_id == "evt_#{charge.external_id}_payment.paid"`, `refund_external_id` nil.
  - body diubah → `Gateway::InvalidSignature`; header hilang → `Gateway::InvalidSignature`; body `"bukan json"` ditandatangani dengan benar → `Gateway::InvalidPayload`; JSON valid tanpa `data.charge_id` → `Gateway::InvalidPayload`.

- [ ] **Step 2: Jalankan** kedua file tes → FAIL.

- [ ] **Step 3: Implementasi** sesuai Interfaces. Tambahkan komentar di `gateway.rb` yang mendaftar kontrak adapter (create_charge, parse_webhook) untuk pembaca yang kelak menulis `Gateway::Midtrans`.

- [ ] **Step 4: Jalankan** tes Step 1 → PASS; `bin/rails zeitwerk:check`; suite penuh tetap 4/32.

- [ ] **Step 5: Commit** `feat: adapter Gateway dan implementasi Gateway::Fake`.

---

### Tugas 6: Penerima callback

**Konsep:** penerima tidak boleh mempercayai apa pun sebelum tanda tangan terbukti benar; lalu keputusan "apa yang berubah" ditentukan oleh status saat ini, bukan oleh isi callback saja.

**Files:**
- Create: `app/services/payment_event_processor.rb`, `app/controllers/webhooks/payments_controller.rb`
- Modify: `config/routes.rb` (`namespace :webhooks { resources :payments, only: :create }`, helper `webhooks_payments_path`)
- Test: `test/services/payment_event_processor_test.rb`, `test/controllers/webhooks/payments_controller_test.rb`

**Interfaces:**
- Consumes: `Gateway.current.parse_webhook`, `Gateway::Event`, `Payment#settle!`, `FakeGateway::WebhookRequest.build`.
- Produces: `PaymentEventProcessor.call(event) -> :applied | :ignored`. Aturan tahap ini: hanya `payment.paid`; cari `Payment.find_by(external_id: event.payment_external_id)`; tidak ketemu → `:ignored`; di dalam `payment.order.with_lock` muat ulang pembayaran, terapkan `settle!` hanya bila `payment.waiting?` dan `order.pending?`, selain itu `:ignored`. Event bertipe lain → `:ignored`. Catat satu baris `Rails.logger.info` berisi tipe, `event_id`, dan hasil.
- `Webhooks::PaymentsController < ActionController::API` (tanpa login, CSRF, dan pemeriksaan browser): `create` memanggil `Gateway.current.parse_webhook(request.raw_post, request.headers)` lalu `PaymentEventProcessor.call`; balas `200` (`head :ok`), `Gateway::InvalidSignature` → `401`, `Gateway::InvalidPayload` → `400`.

- [ ] **Step 1: Tulis tes gagal.** Helper tes: buat pesanan `:pending` (`buat_pesanan`), `Payment` `channel: :gateway, status: :waiting` dengan `external_id` dari `FakeGateway::Charge`, lalu `FakeGateway::WebhookRequest.build(charge:, type: "payment.paid")`. Kirim ke penerima dengan `post webhooks_payments_path, params: request.body, headers: request.headers` (bila `Content-Type` tidak terbawa, pakai kunci `"CONTENT_TYPE"`).
  - Processor: waiting+pending → `:applied`, pembayaran `confirmed`, pesanan `paid`; event `payment.failed` → `:ignored`, tidak ada perubahan; `external_id` tak dikenal → `:ignored`; pesanan `canceled` → `:ignored`, pesanan tetap `canceled` dan pembayaran tetap `waiting` (Review Focus 5); pembayaran sudah `confirmed` → `:ignored`.
  - Controller: request valid → 200 dan pesanan `paid`; **request yang sama dikirim dua kali** → keduanya 200, pesanan `paid`, `paid_at` tidak berubah pada kali kedua (Review Focus 2); tanpa header tanda tangan → 401 tanpa perubahan; **satu karakter body diubah** → 401 tanpa perubahan (Review Focus 1); timestamp 10 menit lalu (`now:` lama saat `build`) → 401; tanda tangan valid untuk `charge_id` tak dikenal → 200 dan tidak ada perubahan; body `"bukan json"` bertanda tangan valid → 400 (Review Focus 3).

- [ ] **Step 2: Jalankan** kedua file tes → FAIL.

- [ ] **Step 3: Implementasi.** Beri komentar `# TAHAP 4/5: pesanan canceled atau pembayaran ganda → refund otomatis` pada cabang yang kini `:ignored`, supaya tahap berikutnya tahu tempatnya.

- [ ] **Step 4: Jalankan** tes Step 1 → PASS; suite penuh tetap 4/32.

- [ ] **Step 5: Commit** `feat: penerima callback bertanda tangan dan pemroses event payment.paid`.

---

### Tugas 7: Pelanggan memulai pembayaran online

**Files:**
- Create: `app/controllers/online_payments_controller.rb`
- Modify: `app/models/payment.rb`, `app/models/order.rb` (`awaiting_payment?`), `config/routes.rb` (di dalam `resources :orders`: `resource :online_payment, only: :create`, helper `order_online_payment_path`), `app/views/orders/_payment.html.erb`
- Test: `test/models/payment_test.rb` (tambah), `test/controllers/online_payments_controller_test.rb`

**Interfaces:**
- Consumes: `Gateway.current.create_charge`, `Gateway.available?`, `Gateway::Error`.
- Produces: `Payment.start_gateway_payment!(order:, return_url:, gateway: Gateway.current) -> Payment` membuat `Payment(channel: :gateway, status: :waiting, amount: order.total)`, memanggil `gateway.create_charge(payment, return_url:)` **di luar transaksi apa pun**, lalu mengisi `external_id` dan `pay_url`. Bila gateway melempar `Gateway::Error`, pembayaran ditandai `failed` dengan `failure_reason` lalu error dilempar ulang.
- `Order#awaiting_payment?` diperlebar: `pending? && (latest_payment.nil? || latest_payment.rejected? || latest_payment.failed?)`. (Perluasan ke `expired`/`canceled` ada di tahap 3.)
- `OnlinePaymentsController#create`: pesanan milik `current_user` (`find`), harus `Gateway.available? && order.awaiting_payment?`; sukses → `redirect_to payment.pay_url, allow_other_host: true`; syarat gagal → redirect ke `order_path` dengan alert "Pesanan ini tidak sedang menunggu pembayaran."; `ActiveRecord::RecordNotUnique` → alert "Pembayaran online sudah dibuat."; `Gateway::Error` → alert "Gagal membuat tagihan. Coba lagi."

- [ ] **Step 1: Tulis tes gagal.**
  - Model: `start_gateway_payment!` menghasilkan `Payment` `waiting` dengan `external_id` dan `pay_url` terisi; dengan `gateway:` berupa objek tiruan yang `create_charge`-nya melempar `Gateway::Error` → `assert_raises(Gateway::Error)` dan pembayaran terakhir pesanan itu `failed` dengan `failure_reason` terisi, lalu `order.awaiting_payment?` kembali `true`.
  - Controller: login sebagai pemilik; `POST order_online_payment_path(order)` → membuat satu `Payment` `waiting`, redirect ke `/fake_gateway/charges/ch_…`; **POST kedua** → redirect ke `order_path` dengan alert, jumlah `Payment` tetap satu (Review Focus 4); pesanan milik user lain → `assert_response :not_found`; pesanan `paid` → alert, tidak ada pembayaran baru; tanpa login → redirect ke login.
  - Tampilan: `GET order_path(order)` memuat tombol "Bayar online" saat menunggu pembayaran; setelah pembayaran `waiting`, memuat "Menunggu pembayaran online" dan tautan "Lanjutkan pembayaran" ke `pay_url`, dan tidak lagi memuat form unggah bukti.

- [ ] **Step 2: Jalankan** kedua file tes → FAIL.

- [ ] **Step 3: Implementasi.** `_payment.html.erb`: tambah cabang `payment&.waiting?` sebelum `awaiting_payment?` (pesan, batas waktu `order.payment_deadline`, tautan lanjutkan); di cabang `awaiting_payment?` tampilkan banner `failure_reason` bila `payment&.failed?`, dan tombol `button_to "Bayar online", order_online_payment_path(order)` bila `Gateway.available?`, di atas form transfer manual dengan pemisah "atau transfer manual". Teks mengikuti gaya Indonesia yang ada.

- [ ] **Step 4: Jalankan** tes Step 1 → PASS; suite penuh tetap 4/32.

- [ ] **Step 5: Commit** `feat: pelanggan bisa memulai pembayaran online lewat gateway`.

---

### Tugas 8: Tes ujung-ke-ujung dan eksperimen belajar

**Konsep:** menyambungkan semua bagian di satu tes, lalu mencoba sendiri serangan sederhana dari luar.

**Files:**
- Test: `test/integration/online_payment_flow_test.rb`

**Interfaces:**
- Consumes: semua tugas di atas.

- [ ] **Step 1: Tulis tes** (`ActionDispatch::IntegrationTest` + `include ActiveJob::TestHelper`): login pelanggan → `POST order_online_payment_path` → ambil `pay_url` dari redirect → `PATCH` ke path itu → `FakeGateway.transport` diganti lambda yang melakukan `post webhooks_payments_path, params: body, headers: headers` ke sesi tes ini dan mengembalikan `Net::HTTPOK` bila `response.successful?` (kembalikan transport asli di `teardown`) → panggil **`perform_enqueued_jobs`** tanpa blok setelah request selesai (bentuk blok akan menjalankan job di dalam request dan membuat `post` bersarang) → pesanan `paid`, `GET order_path` memuat teks "Pembayaran sudah dikonfirmasi".

- [ ] **Step 2: Jalankan** `bin/rails test test/integration/online_payment_flow_test.rb` → PASS (jika gagal, perbaiki akar masalahnya di tugas pemiliknya, bukan di tes ini).

- [ ] **Step 3: Jalankan seluruh suite** `bin/rails test` → hanya 4 failures dan 32 errors yang lama.

- [ ] **Step 4: Eksperimen manual** (untuk dibahas bersama pengguna, bukan otomatis): jalankan `bin/rails server`, buat pesanan, klik "Bayar online", klik "Bayar berhasil (simulasi)", lihat `log/development.log` untuk baris `[webhook] payment.paid … applied`. Lalu coba:
  - `curl -i -X POST localhost:3000/webhooks/payments -d '{}'` → `HTTP/1.1 401`.
  - Ambil request asli dari `rails console` (`FakeGateway::WebhookRequest.build(charge: FakeGateway::Charge.last, type: "payment.paid")`), kirim dengan `curl` dua kali → dua-duanya 200, pesanan tidak berubah lagi; ubah satu karakter body → 401.
  - Hentikan server sebelum klik bayar, nyalakan lagi → lihat job mencoba ulang dengan backoff.

- [ ] **Step 5: Commit** `test: alur pembayaran online ujung ke ujung`.

---

## Self-review

- **Cakupan spec tahap 1:** adapter (Tugas 5), gateway tiruan + halaman (3, 4), job + retry (3), tanda tangan + penerima (2, 6), pembayaran sukses (6, 7, 8), sisi pelanggan bagian 5.7 (7), tombol hilang di production (5, 7), `webhook_events` dan status gagal/kedaluwarsa/batal/refund sengaja ditunda ke tahap 2 sampai 5.
- **Konsistensi nama:** `Gateway::Event`, `Gateway::Charge`, `FakeGateway::Charge`, `FakeGateway::Signature.sign/verify!`, `FakeGateway::WebhookRequest.build`, `FakeGateway.transport`, `Payment#settle!`, `Payment.start_gateway_payment!`, `PaymentEventProcessor.call`, `Gateway.available?` dipakai seragam di semua tugas.
- **Urutan ketergantungan:** route halaman tiruan (Tugas 4) ada sebelum `create_charge` memakainya (Tugas 5); `settle!` (Tugas 1) ada sebelum prosesor (Tugas 6).
- **Celah yang diketahui dan disengaja di tahap ini:** callback `payment.paid` untuk pesanan yang sudah dibatalkan hanya diabaikan (uang masuk tanpa refund) dan tagihan `waiting` belum dibatalkan saat pesanan dibatalkan; keduanya ditutup tahap 4 dan 5.
