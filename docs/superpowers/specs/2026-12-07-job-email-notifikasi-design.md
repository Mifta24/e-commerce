# Job Background, Email, Notifikasi Dalam Aplikasi, Retry, dan Pekerjaan Terjadwal — Desain

Tanggal: 2026-12-07. Status: menunggu persetujuan pemilik.

## Tujuan dan alasan
Pemilik proyek ingin **belajar** membangun: Active Job workers, email, notifikasi dalam aplikasi, retry, dan pekerjaan terjadwal. Cara belajarnya: pemilik menulis kodenya sendiri, Claude membimbing langkah demi langkah (menjelaskan konsep, memberi tugas kecil, memeriksa hasilnya). Claude tidak menulis fitur ini sendirian.

Wadahnya satu fitur nyata: **notifikasi pesanan**. Saat sesuatu terjadi pada pesanan, sebuah job background membuat notifikasi di aplikasi dan mengirim email, dengan retry kalau gagal, plus pengingat terjadwal untuk pesanan yang belum dibayar.

Pemilik sudah punya Redis (container Docker `redis-dev`, redis:7, port 6379, sudah dipakai ActionCable di development) dan ingin memakainya untuk job.

## Keputusan pemilik
- **Backend job: Sidekiq di atas Redis, di semua environment (development, test/CI, production), menggantikan Solid Queue.** Pemilik memilih ini dari tiga opsi (A: Sidekiq di semua environment; B: Sidekiq hanya di development; C: Solid Queue tetap).
- Active Job tetap dipakai sebagai API (`perform_later`, `retry_on`, `deliver_later`); hanya mesin di bawahnya yang berganti.
- Pemilik ingin dibimbing sambil belajar (bukan hasil jadi).

## Pendekatan
**Backend job** (sudah diputuskan pemilik, lihat atas).
- A. Sidekiq + Redis di semua environment — dipilih. Dev dan production sama; ada Sidekiq Web UI untuk melihat antrean/retry/job gagal; konsekuensi: jadwal berpindah dari `config/recurring.yml` ke gem penjadwal, dan production + CI butuh Redis.
- B. Sidekiq hanya di development — ditolak: perilaku retry/jadwal beda antara dev dan production.
- C. Solid Queue tetap — ditolak: tidak memakai Redis seperti keinginan pemilik.

**Cara memicu notifikasi** (pilihan Claude; bisa diganti saat persetujuan).
- 1. Callback model (`after_update`) — ditolak: tersembunyi, sulit diuji, bisa terpicu oleh update yang tidak relevan.
- 2. **Pemanggilan eksplisit di akhir method transisi yang sudah ada** (mis. `Payment#confirm!`, `Order#ship`...) yang meng-enqueue satu job — **dipilih**: sesuai gaya kode saat ini (transisi sudah terkumpul di method bernama), mudah dibaca dan diuji.
- 3. Event bus (ActiveSupport::Notifications) — ditolak: berlebihan untuk toko tunggal dan menyulitkan belajar.

## Cakupan: lima tahap belajar
Setiap tahap berakhir dengan sesuatu yang bisa dilihat pemilik (di Sidekiq Web UI, di inbox email dev, di navbar) dan tes Minitest.

1. **Sidekiq + Redis.** Tambah gem, set `queue_adapter` di semua environment, `REDIS_URL` dari `.env`, jalankan web + worker bersamaan di development (Procfile / `bin/dev`), mount Sidekiq Web UI hanya untuk admin, pindahkan job yang ada (`SubmitRefundJob`, `FakeGateway::DeliverWebhookJob`, dan tiga job terjadwal) ke Sidekiq. Aktifkan service Redis di `.github/workflows/ci.yml`; di `config/deploy.yml` (template Kamal yang belum diisi) cukup menyiapkan bentuk accessory Redis dan proses worker Sidekiq, tanpa deploy sungguhan. Hapus gem `solid_queue`/`solid_cable`, `config/queue.yml`, `plugin :solid_queue` di Puma, dan entri `clear_solid_queue_finished_jobs`; folder migrasi dan database `queue`/`cable` production dibiarkan (tidak ada yang dihapus secara destruktif).
2. **Email transaksional.** `OrderMailer` dengan email: pesanan dibuat, pembayaran dikonfirmasi, pembayaran ditolak, pesanan dikirim (dengan kurir + resi). Dikirim lewat `deliver_later`. Di development ditangkap oleh inbox lokal (usulan Claude: container Mailpit, SMTP localhost:1025). Konfigurasi SMTP production hanya bentuknya (kredensial dari environment/credentials); penyedia SMTP sungguhan bukan bagian pekerjaan ini.
3. **Notifikasi dalam aplikasi.** Model `Notification` (user, jenis, objek terkait polimorfik, `read_at`), ikon lonceng di navbar dengan jumlah belum dibaca, halaman daftar, tandai dibaca, dan pembaruan realtime lewat Turbo Streams (ActionCable). Karena Redis sekarang ada di production, adapter ActionCable production ikut berpindah dari `solid_cable` ke Redis (pilihan Claude).
4. **Retry dan kegagalan.** `retry_on` untuk galat sementara (SMTP/jaringan) dengan backoff, `discard_on` untuk data yang sudah hilang, idempotensi (retry tidak boleh membuat notifikasi/email ganda), peran Sidekiq retry vs Active Job retry, dead set, dan cara memicu ulang job gagal dari Web UI.
5. **Pekerjaan terjadwal.** Gem `sidekiq-cron` menggantikan `config/recurring.yml` untuk tiga job yang sudah ada, ditambah job baru: **pengingat pesanan belum dibayar** (sekian jam sebelum batas bayar; angka diambil dari konfigurasi deadline yang sudah ada), memakai kolom penanda `reminded_at` agar tiap pesanan hanya diingatkan sekali.

### Event yang dinotifikasi (usulan Claude; pemilik belum menyebut daftarnya)
- Ke pelanggan: pesanan dibuat, pembayaran dikonfirmasi, pembayaran ditolak, pesanan dikirim, pengingat belum bayar, pesanan dibatalkan otomatis karena tidak dibayar, keputusan permintaan retur, refund berhasil.
- Ke admin (in-app saja, tanpa email): bukti bayar masuk menunggu verifikasi, permintaan retur baru.

## Bukan tujuan
- Web push, SMS, WhatsApp.
- Pengaturan preferensi notifikasi per pengguna, email digest/ringkasan.
- Notifikasi/email untuk pesan chat.
- Penyedia SMTP production sungguhan dan domain pengirim (hanya bentuk konfigurasi).
- Multi-store.
- Menulis ulang logika bisnis transisi pesanan/pembayaran/retur; kita hanya menambah pemanggilan di akhirnya.

## Anti-tujuan (dianggap gagal walau secara teknis jalan)
- Email atau notifikasi ganda karena job di-retry atau dijalankan dua kali.
- Gagal kirim email/notifikasi membuat checkout, konfirmasi pembayaran, atau transisi pesanan ikut gagal atau ter-rollback.
- Job di-enqueue sebelum transaksi database commit, lalu worker tidak menemukan record (`RecordNotFound`) atau membaca status lama.
- Pengguna A bisa melihat, menerima siaran realtime, atau menandai dibaca notifikasi pengguna B.
- Sidekiq Web UI dapat diakses publik atau oleh non-admin.
- Isi email/notifikasi merender input pengguna sebagai HTML mentah (XSS), atau membocorkan data pelanggan lain.
- Job terjadwal berjalan ganda saat ada lebih dari satu proses worker/instance (mis. dua pengingat untuk satu pesanan).
- Perilaku development berbeda dari production sehingga yang dipelajari tidak berlaku saat deploy.
- Pemilik menerima kode jadi tanpa paham alasannya (tujuan belajar gagal).

## Batasan
- Rails 8.1, PostgreSQL, Minitest, pola kode yang sudah ada (transisi di model, job di `app/jobs`, pengaturan di `config/x`/initializer).
- Redis `redis-dev` (redis:7) sudah berjalan lokal; tidak boleh menghapus data Redis lain di dalamnya (pakai nomor database/prefix terpisah dari ActionCable dev yang memakai `/1`).
- Redis harus tersedia di CI dan, kelak, di production; `config/deploy.yml` masih template dan `ci.yml` hanya punya blok komentar untuk Redis.
- Jadwal job (`sidekiq-cron`) hanya aktif di production, seperti `recurring.yml` sekarang; di development/test job dipicu manual (pilihan Claude, agar job pembatal pesanan tidak jalan diam-diam di data dev).
- File `.env` berisi konfigurasi lokal pemilik; hanya variabel yang dibutuhkan (`REDIS_URL`) yang disentuh, dan nilainya tidak dicetak ke log/dokumen.
- Pesan UI dan isi email dalam bahasa Indonesia, mengikuti aplikasi.
- Mode bimbingan: pemilik yang mengetik kode; Claude memberi penjelasan, tugas, dan review di tiap tahap.

## Diserahkan ke pembimbing/pembangun
- Urutan tugas kecil di dalam tiap tahap dan kedalaman penjelasan konsep.
- Nama kelas, kolom, dan tampilan detail lonceng/daftar notifikasi (ikuti gaya CSS yang ada).
- Pilihan versi gem dan cara menjalankan proses worker di development.
- Jumlah jam pengingat belum bayar (default usulan: 2 jam sebelum batas bayar).
- Isi teks tiap email.
