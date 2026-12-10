# Web Push Pelanggan — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.
>
> **Cara mengerjakan plan ini (keputusan pemilik):** pemilik menulis kodenya sendiri; Claude membimbing per task — menjelaskan konsepnya dulu, lalu memeriksa test dan kode pemilik sebelum lanjut ke task berikutnya. Claude tidak menulis kode fitur.

**Goal:** Pelanggan menerima notifikasi push di browser/HP untuk lima kejadian pesanan penting, bisa memilih jenisnya, dan tetap menerima lonceng + email kalau push tidak sampai.

**Architecture:** Browser berlangganan lewat service worker bawaan Rails dan Stimulus controller, lalu subscription disimpan di `push_subscriptions`. Saat `Notification` baru dibuat, `after_create_commit` meng-enqueue `WebPushJob`, yang mengecek jenis + preferensi lalu memecah pengiriman menjadi satu `WebPushDeliveryJob` per perangkat (agar retry satu perangkat tidak mengirim ulang ke perangkat lain). Delivery job memanggil gem `web-push`; 404/410 menghapus subscription, error sementara di-retry.

**Tech Stack:** Rails 8.1, gem `web-push`, Sidekiq, Stimulus + importmap, PostgreSQL, Minitest 6.1.

**Spec:** [docs/superpowers/specs/2026-12-09-web-push-customer-design.md](../specs/2026-12-09-web-push-customer-design.md)

## Global Constraints

- Jenis yang boleh di-push, persis: `payment_confirmed`, `payment_rejected`, `order_shipped`, `unpaid_reminder`, `refund_account_needed`. Jenis lain tidak pernah di-push.
- Tidak ada baris preferensi = push **aktif**.
- Kunci VAPID hanya dari ENV: `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`, `VAPID_SUBJECT` (`mailto:` kontak toko). `.env` tidak di-commit. Kunci privat tidak pernah dikirim ke browser atau ditulis ke log.
- Production di luar cakupan (tanpa secret Kamal, tanpa HTTPS).
- Lonceng (`NotificationJob`, `broadcast_bell`) dan email (`Notifier`, `OrderMailer`) tidak diubah perilakunya.
- Teks tampilan bahasa Indonesia; isi push = `notification_text` + path pesanan, tidak ada data lain.
- Test tidak pernah memanggil push service sungguhan. Minitest 6 tidak punya `stub`, jadi pakai `WebPushTestHelper` (Task 4).
- Tidak menambah bundler JS.

## Review Focus

1. **Redis/antrean mati saat notifikasi dibuat:** `Notification` tetap tersimpan dan lonceng tetap jalan; enqueue push yang gagal hanya di-log. Ditest di Task 6.
2. **Satu dari dua perangkat sudah kedaluwarsa:** perangkat yang masih hidup tetap menerima push, yang mati dihapus. Ditest di Task 6 (fan-out) dan Task 4 (hapus).
3. **Browser dipakai bergantian (A logout, B login, B berlangganan):** subscription pindah ke B, dan A tidak lagi menerima push di browser itu. Ditest di Task 2.
4. **Semua toggle preferensi dimatikan lalu disimpan** (form tanpa checkbox tercentang): kelima jenis tersimpan `push_enabled: false`, bukan diabaikan. Ditest di Task 5.
5. **Kunci VAPID belum diisi** (clone baru, atau production): tidak ada job yang crash berulang; `WebPushJob` berhenti diam-diam dan halaman pengaturan menampilkan "belum tersedia". Ditest di Task 6 dan Task 3.

---

### Task 1: Gem, kunci VAPID, dan model `PushSubscription`

**Files:**
- Modify: `Gemfile` (tambah `gem "web-push"`)
- Create: `config/initializers/web_push.rb`
- Create: migration `create_push_subscriptions`
- Create: `app/models/push_subscription.rb`
- Modify: `app/models/user.rb` (asosiasi)
- Test: `test/models/push_subscription_test.rb`

**Interfaces:**
- Produces: `Rails.configuration.x.vapid` (`ActiveSupport::OrderedOptions`) dengan `.public_key`, `.private_key`, `.subject` dari ENV (bisa `nil`), dan `PushSubscription.vapid_configured? -> Boolean` yang memeriksa ketiganya `present?` **saat dipanggil** (bukan saat boot), sehingga test bisa mengosongkan kunci.
- Produces: tabel `push_subscriptions`: `user_id` (FK, not null), `endpoint` (text, not null, **unique index**), `p256dh` (string, not null), `auth` (string, not null), `user_agent` (string), timestamps.
- Produces: `PushSubscription belongs_to :user`; `User has_many :push_subscriptions, dependent: :destroy`.

- [ ] **Step 1:** `bundle add web-push`, lalu buat kunci di `bin/rails runner 'k = WebPush.generate_key; puts "VAPID_PUBLIC_KEY=#{k.public_key}\nVAPID_PRIVATE_KEY=#{k.private_key}"'` dan tempel ke `.env` bersama `VAPID_SUBJECT=mailto:...`. Cek `git status` tidak menampilkan `.env`.
- [ ] **Step 2: Tulis test yang gagal** di `test/models/push_subscription_test.rb`:
  - `"is valid with endpoint, p256dh and auth"` → `assert sub.valid?`
  - `"requires endpoint, p256dh and auth"` → masing-masing kosong membuat `sub.errors[:endpoint|:p256dh|:auth]` tidak kosong
  - `"endpoint is unique"` → subscription kedua dengan endpoint sama `assert_not valid?`
  - `"is destroyed with its user"` → `assert_difference "PushSubscription.count", -1 { user.destroy }` (user tanpa order)
- [ ] **Step 3:** Jalankan `bin/rails test test/models/push_subscription_test.rb` → FAIL (`uninitialized constant PushSubscription`).
- [ ] **Step 4:** Buat migration, model (validasi presence ketiga kolom + uniqueness `endpoint`), asosiasi User, initializer (`Rails.configuration.x.vapid` diisi dari ENV), dan `PushSubscription.vapid_configured?`. Tambah test `"vapid_configured? is false when a key is blank"` di file test yang sama. `bin/rails db:migrate`.
- [ ] **Step 5:** Jalankan test → PASS. Jalankan `bin/rails test` → semua test lama tetap hijau.
- [ ] **Step 6:** Commit `feat: add web-push gem, VAPID config and PushSubscription model`.

---

### Task 2: `PushSubscriptionsController` (simpan & hapus perangkat)

**Files:**
- Create: `app/controllers/push_subscriptions_controller.rb`
- Modify: `config/routes.rb` (`resource :push_subscription, only: %i[create destroy]`)
- Test: `test/controllers/push_subscriptions_controller_test.rb`

**Interfaces:**
- Consumes: `PushSubscription`, `current_user` (Task 1).
- Produces: `POST /push_subscription` dengan JSON `{ push_subscription: { endpoint:, keys: { p256dh:, auth: } } }` (bentuk persis `PushSubscription.toJSON()` dari browser) → `201 Created`; data tidak lengkap → `422`.
- Produces: `DELETE /push_subscription` dengan `{ endpoint: }` → `204 No Content` (juga 204 jika endpoint tidak ditemukan atau bukan milik user ini, tanpa menghapus apa pun).

- [ ] **Step 1: Tulis test yang gagal** (pola setup seperti `notifications_controller_test.rb`, login dengan `sign_in_as`):
  - `"a guest is sent to the login page"` → POST tanpa login `assert_redirected_to new_session_path`
  - `"saves the subscription for the current user"` → `assert_difference "@user.push_subscriptions.count", 1`, `assert_response :created`, kolom `p256dh`/`auth`/`user_agent` terisi
  - `"subscribing the same endpoint twice keeps one row"` → `assert_no_difference "PushSubscription.count"` pada POST kedua
  - **Review Focus 3** `"an endpoint used by another user moves to the current user"` → buat subscription milik `@other` dengan endpoint E, POST E sebagai `@user` → `assert_equal @user, PushSubscription.find_by(endpoint: E).user`
  - `"rejects an incomplete subscription"` → tanpa `keys` → `assert_response :unprocessable_content`, tidak ada baris baru
  - `"deletes only the current user's subscription"` → DELETE endpoint milik `@other` → baris `@other` tetap ada, response 204
- [ ] **Step 2:** Jalankan → FAIL (route tidak ada).
- [ ] **Step 3:** Implementasi. `create`: `params.expect(push_subscription: [ :endpoint, { keys: [ :p256dh, :auth ] } ])`, lalu `PushSubscription.find_or_initialize_by(endpoint:)`, assign `user: current_user`, kunci, `user_agent: request.user_agent`, `save` → `head :created` / `head :unprocessable_content`. `destroy`: `current_user.push_subscriptions.find_by(endpoint: params[:endpoint])&.destroy` → `head :no_content`. Kalau `params.expect` gagal dengan `ActionController::ParameterMissing`, pastikan hasilnya tetap 4xx (Rails memberi 400; sesuaikan test atau rescue menjadi 422 — pilih satu dan samakan dengan test).
- [ ] **Step 4:** Jalankan test → PASS.
- [ ] **Step 5:** Commit `feat: save and remove push subscriptions per device`.

---

### Task 3: Service worker, tombol berlangganan, dan halaman pengaturan

**Files:**
- Modify: `config/routes.rb` (aktifkan baris 131: `get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker`; tambah `resource :notification_settings, only: %i[show update]`)
- Modify: `app/views/pwa/service-worker.js` (aktifkan dua handler yang sudah ada sebagai komentar)
- Create: `app/javascript/controllers/push_subscription_controller.js`
- Create: `app/controllers/notification_settings_controller.rb` (`show` saja di task ini)
- Create: `app/views/notification_settings/show.html.erb`
- Modify: `app/views/profiles/show.html.erb` (tombol "Pengaturan notifikasi")
- Test: `test/controllers/notification_settings_controller_test.rb`

**Interfaces:**
- Consumes: `POST`/`DELETE /push_subscription` (Task 2), `Rails.configuration.x.vapid` (Task 1).
- Produces: `/service-worker.js` yang menerima payload `{ title, options: { body, icon, data: { path } } }` dan membuka `data.path` saat diklik. Task 6 mengirim bentuk persis ini.
- Produces: elemen `data-controller="push-subscription"` dengan value `public-key` (kunci publik VAPID) dan target `status`, `enableButton`, `disableButton`.

- [ ] **Step 1: Tulis test yang gagal:**
  - `"serves the service worker at the site root"` → `get "/service-worker.js"` → `assert_response :success`, body memuat `addEventListener("push"`
  - `"settings page requires login"` → redirect ke `new_session_path`
  - `"settings page passes the VAPID public key to the browser"` → dengan `Rails.configuration.x.vapid.public_key` diset di test, halaman memuat `data-push-subscription-public-key-value="<kunci>"` dan **tidak** memuat kunci privat
  - **Review Focus 5** `"settings page says push is unavailable when VAPID keys are missing"` → kunci dikosongkan → teks "Notifikasi push belum tersedia" dan tidak ada tombol aktifkan
  - (Kembalikan nilai konfigurasi di `teardown`.)
- [ ] **Step 2:** Jalankan → FAIL.
- [ ] **Step 3:** Aktifkan route + isi service worker; buat controller `show` dan view.
- [ ] **Step 4:** Tulis Stimulus controller. Alur `connect()`: kalau `!("serviceWorker" in navigator) || !("PushManager" in window)` → status "Browser ini tidak mendukung notifikasi push"; kalau `Notification.permission === "denied"` → status "Izin notifikasi diblokir di pengaturan browser"; kalau tidak, `navigator.serviceWorker.register("/service-worker.js")` lalu `pushManager.getSubscription()` untuk menentukan tombol mana yang tampil. `enable()`: `Notification.requestPermission()` → `pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: <kunci publik di-decode dari base64url ke Uint8Array> })` → `fetch("/push_subscription", { method: "POST", headers: { "Content-Type": "application/json", "X-CSRF-Token": <meta csrf-token> }, body: JSON.stringify({ push_subscription: sub.toJSON() }) })`. `disable()`: `sub.unsubscribe()` lalu `DELETE` dengan `endpoint`.
- [ ] **Step 5:** Jalankan test → PASS.
- [ ] **Step 6: Verifikasi manual di browser** (`bin/dev`, `http://localhost:3000`, login sebagai pelanggan): buka pengaturan notifikasi → klik "Aktifkan" → izinkan → `bin/rails runner 'p PushSubscription.last'` menampilkan baris milik user itu. DevTools → Application → Service Workers menampilkan `/service-worker.js` aktif. Klik "Matikan" → baris hilang.
- [ ] **Step 7:** Commit `feat: service worker and push subscription button`.

---

### Task 4: `WebPushDeliveryJob` (kirim ke satu perangkat)

**Files:**
- Create: `test/test_helpers/web_push_test_helper.rb` (+ `require_relative` dan `include` di `test/test_helper.rb`)
- Create: `app/jobs/web_push_delivery_job.rb`
- Test: `test/jobs/web_push_delivery_job_test.rb`

**Interfaces:**
- Consumes: `PushSubscription`, `Rails.configuration.x.vapid` (Task 1).
- Produces: `WebPushDeliveryJob.perform_later(push_subscription, payload_json)`, dengan `payload_json` berupa String JSON berbentuk seperti di Task 3.
- Produces: `capture_web_push(raise_with: nil) { |calls| ... }` untuk dipakai test Task 6.

Helper test (diberikan utuh karena tekniknya tidak terlihat dari namanya — Minitest 6 tidak punya `stub`):

```ruby
module WebPushTestHelper
  # Replaces WebPush.payload_send for the block; records each call's keyword args in `calls`.
  # raise_with: an exception, or a lambda(endpoint) -> exception/nil, to simulate a push service error.
  def capture_web_push(raise_with: nil)
    calls = []
    original = WebPush.method(:payload_send)
    WebPush.define_singleton_method(:payload_send) do |**args|
      calls << args
      error = raise_with.respond_to?(:call) ? raise_with.call(args[:endpoint]) : raise_with
      raise error if error
    end
    yield calls
    calls
  ensure
    WebPush.define_singleton_method(:payload_send, original)
  end

  # WebPush::ResponseError subclasses need (response, host); only response.body is read.
  def push_error(klass)
    klass.new(Struct.new(:body).new(""), "push.example")
  end
end
```

- [ ] **Step 1: Tulis test yang gagal** (`ActiveJob::TestCase`):
  - `"sends the payload to the subscription's endpoint with the VAPID keys"` → `calls.sole` memuat `endpoint`, `p256dh`, `auth`, `message: payload_json`, dan `vapid: { subject:, public_key:, private_key: }` dari konfigurasi
  - `"deletes the subscription when it has expired (410)"` → `raise_with: push_error(WebPush::ExpiredSubscription)` → `assert_difference "PushSubscription.count", -1`, tidak raise
  - `"deletes the subscription when it is invalid (404)"` → sama dengan `WebPush::InvalidSubscription`
  - `"retries later on a temporary push service error"` → `raise_with: push_error(WebPush::PushServiceError)` → `assert_enqueued_with(job: WebPushDeliveryJob)` dan subscription **tetap ada**
  - `"retries later on a timeout"` → `raise_with: Net::OpenTimeout.new` → sama
- [ ] **Step 2:** Jalankan → FAIL. (Setelah `bundle install`, buka sumber gem `bundle open web-push` dan cek nama kelas error di atas memang ada; sesuaikan test jika berbeda.)
- [ ] **Step 3:** Implementasi `perform(push_subscription, payload_json)` dengan `WebPush.payload_send(message:, endpoint:, p256dh:, auth:, vapid: {...})`; `rescue WebPush::ExpiredSubscription, WebPush::InvalidSubscription` → `push_subscription.destroy`. `retry_on WebPush::PushServiceError, WebPush::TooManyRequests, Net::OpenTimeout, Net::ReadTimeout, SystemCallError, wait: :polynomially_longer, attempts: 5` (pola `SubmitRefundJob`). Subscription yang sudah terhapus sebelum job jalan sudah ditangani `discard_on ActiveJob::DeserializationError` di `ApplicationJob`.
- [ ] **Step 4:** Jalankan test → PASS.
- [ ] **Step 5:** Commit `feat: deliver a web push to one device with cleanup and retry`.

---

### Task 5: Preferensi notifikasi

**Files:**
- Create: migration `create_notification_preferences`
- Create: `app/models/notification_preference.rb`
- Modify: `app/models/user.rb`
- Modify: `app/controllers/notification_settings_controller.rb` (`update`)
- Modify: `app/views/notification_settings/show.html.erb` (form toggle)
- Test: `test/models/notification_preference_test.rb`, tambah ke `test/controllers/notification_settings_controller_test.rb`

**Interfaces:**
- Produces: `NotificationPreference::KINDS` = lima jenis dari Global Constraints (frozen, String).
- Produces: tabel `notification_preferences`: `user_id` (FK), `kind` (string, not null), `push_enabled` (boolean, not null, default `true`), unique index `[user_id, kind]`.
- Produces: `User#push_enabled_for?(kind) -> Boolean` → `false` jika `kind` tidak ada di `KINDS`; selain itu `true` kecuali ada baris `push_enabled: false`.
- Produces: `PATCH /notification_settings` dengan `push_kinds: [...]` → simpan kelima jenis, redirect ke `notification_settings_path` dengan notice "Pengaturan notifikasi disimpan.".

- [ ] **Step 1: Tulis test model yang gagal:**
  - `"push is enabled by default for a pushable kind"` → `assert user.push_enabled_for?("order_shipped")`
  - `"push is disabled when the preference says so"`
  - `"kinds outside the list are never pushable"` → `assert_not user.push_enabled_for?("order_created")`, juga `"payment_submitted"`
  - `"kind must be one of the pushable kinds"` dan `"one preference per user and kind"`
- [ ] **Step 2: Tulis test controller yang gagal:**
  - `"saves the checked kinds as enabled and the rest as disabled"` → kirim `push_kinds: ["order_shipped"]` → `order_shipped` true, empat lainnya false
  - **Review Focus 4** `"unchecking every kind disables all of them"` → kirim form dengan field tersembunyi kosong (`push_kinds: [""]`) → kelima jenis false
  - `"ignores kinds outside the list"` → `push_kinds: ["payment_submitted"]` tidak membuat baris untuk jenis itu
- [ ] **Step 3:** Jalankan → FAIL.
- [ ] **Step 4:** Implementasi. Form memakai `collection_check_boxes` (otomatis menambah hidden field kosong) dengan label bahasa Indonesia per jenis. `update` meng-upsert lima baris milik `current_user` dalam satu transaksi.
- [ ] **Step 5:** Jalankan test → PASS, lalu cek tampilan di browser.
- [ ] **Step 6:** Commit `feat: per-kind push notification preferences`.

---

### Task 6: `WebPushJob` dan hook di `Notification`

**Files:**
- Create: `app/jobs/web_push_job.rb`
- Modify: `app/models/notification.rb` (`after_create_commit :enqueue_web_push`)
- Test: `test/jobs/web_push_job_test.rb`, tambah ke `test/models/notification_test.rb`

**Interfaces:**
- Consumes: `User#push_enabled_for?`, `NotificationPreference::KINDS` (Task 5), `WebPushDeliveryJob` (Task 4), `capture_web_push` (Task 4), `NotificationsHelper#notification_text` dan `#notification_target_path` (sudah ada; pakai lewat `ApplicationController.helpers`).
- Produces: `WebPushJob.perform_later(notification)` → untuk setiap `notification.user.push_subscriptions`, enqueue `WebPushDeliveryJob.perform_later(subscription, payload_json)` dengan payload:
  ```json
  { "title": "E Commerce", "options": { "body": "<notification_text>", "icon": "/icon.png", "data": { "path": "<notification_target_path>" } } }
  ```

- [ ] **Step 1: Tulis test job yang gagal:**
  - `"enqueues one delivery per device of the notification's user"` → user dengan 2 subscription, user lain dengan 1 → `assert_enqueued_jobs 2, only: WebPushDeliveryJob`
  - `"the payload carries the notification text and the order path"` → `JSON.parse` argumen kedua: `body == "Pesanan #{invoice} sudah dikirim."`, `data.path == "/orders/#{order.id}"`
  - `"does nothing for a kind that is not pushable"` (`order_created`) → `assert_no_enqueued_jobs only: WebPushDeliveryJob`
  - `"does nothing when the user turned the kind off"`
  - **Review Focus 5** `"does nothing when VAPID keys are missing"` → kosongkan konfigurasi → tidak ada delivery job, tidak raise
  - **Review Focus 2** `"a dead device does not stop the others"` → dua subscription, jalankan dengan `perform_enqueued_jobs` di dalam `capture_web_push(raise_with: ->(ep) { push_error(WebPush::ExpiredSubscription) if ep == dead })` → `calls.size == 2`, subscription mati terhapus, yang hidup tetap ada
- [ ] **Step 2: Tulis test model yang gagal** (di `notification_test.rb`):
  - `"creating a pushable notification enqueues WebPushJob"` → `assert_enqueued_with(job: WebPushJob)` saat `Notification.create!(kind: "order_shipped", ...)`
  - `"creating a non-pushable notification enqueues no WebPushJob"`
  - **Review Focus 1** `"the notification is still saved when enqueueing the push fails"` → ganti sementara `WebPushJob.perform_later` agar raise (teknik `define_singleton_method` + kembalikan di `ensure`, sama seperti helper Task 4) → `assert_difference "Notification.count", 1`, tidak raise
- [ ] **Step 3:** Jalankan → FAIL.
- [ ] **Step 4:** Implementasi. `WebPushJob#perform(notification)`: `return` jika `!PushSubscription.vapid_configured?` atau `!user.push_enabled_for?(notification.kind)`; bangun payload sekali; enqueue satu delivery per subscription. Di `Notification`: callback `enqueue_web_push` hanya untuk `NotificationPreference::KINDS`, dibungkus `rescue StandardError` + `Rails.logger.error` seperti `broadcast_bell`.
- [ ] **Step 5:** Jalankan `bin/rails test` → seluruh suite PASS (termasuk `notification_triggers_test.rb` dan `notifier_test.rb` yang tidak boleh berubah).
- [ ] **Step 6: Verifikasi end-to-end di browser:** dengan Sidekiq berjalan dan perangkat sudah berlangganan (Task 3), tutup tab situs, lalu kirim pesanan milik user itu sebagai admin (atau `bin/rails runner 'Notifier.call(:order_shipped, Order.find(ID))'`). Notifikasi muncul di OS; klik membuka `/orders/ID`. Matikan `order_shipped` di pengaturan → ulangi → tidak ada push, tetapi lonceng dan email tetap ada. Ubah endpoint di database menjadi kedaluwarsa (atau unsubscribe dari DevTools) → kirim lagi → baris subscription terhapus di log/console.
- [ ] **Step 7:** Commit `feat: send web push for customer notifications`.
