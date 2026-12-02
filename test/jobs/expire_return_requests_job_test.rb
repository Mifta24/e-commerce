require "test_helper"

class ExpireReturnRequestsJobTest < ActiveJob::TestCase
  setup do
    @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)
  end

  # permintaan yang sudah disetujui dengan batas kirim balik sebesar `batas` dari sekarang
  def buat_disetujui(batas:)
    pesanan = buat_pesanan_selesai
    retur = buat_permintaan_retur(pesanan)
    retur.approve
    retur.update_columns(ship_back_deadline: batas)
    [ pesanan, retur ]
  end

  test "permintaan lewat batas menjadi expired dan resolved_at terisi" do
    _, retur = buat_disetujui(batas: 1.hour.ago)

    ExpireReturnRequestsJob.perform_now

    retur.reload
    assert retur.expired?
    assert_in_delta Time.current, retur.resolved_at, 5.seconds
  end

  test "permintaan yang belum lewat batas tidak berubah" do
    _, retur = buat_disetujui(batas: 1.hour.from_now)

    ExpireReturnRequestsJob.perform_now

    assert retur.reload.approved?
    assert_nil retur.resolved_at
  end

  test "permintaan shipped_back yang batasnya sudah lewat tidak disentuh" do
    pesanan, retur = buat_disetujui(batas: 1.hour.from_now)
    retur.ship_back(courier: "JNE", tracking_number: "RESI1")
    retur.update_columns(ship_back_deadline: 1.day.ago)

    ExpireReturnRequestsJob.perform_now

    assert retur.reload.shipped_back?
    assert_equal "RESI1", retur.return_tracking_number
  end

  test "satu permintaan yang gagal diproses tidak menghentikan yang lain" do
    _, rusak = buat_disetujui(batas: 2.hours.ago)
    rusak.photos.purge # update! akan gagal validasi "minimal 1 foto"
    _, baik = buat_disetujui(batas: 1.hour.ago)

    assert_nothing_raised { ExpireReturnRequestsJob.perform_now }

    assert rusak.reload.approved?
    assert baik.reload.expired?
  end

  test "menjalankan job dua kali tidak mengubah resolved_at" do
    _, retur = buat_disetujui(batas: 1.hour.ago)
    ExpireReturnRequestsJob.perform_now
    pertama = retur.reload.resolved_at

    travel_to(2.hours.from_now) { ExpireReturnRequestsJob.perform_now }

    assert_equal pertama, retur.reload.resolved_at
  end

  test "job tidak membuat refund dan tidak mengubah stok atau status pesanan" do
    pesanan, _ = buat_disetujui(batas: 1.hour.ago)

    assert_no_difference -> { Refund.count } do
      ExpireReturnRequestsJob.perform_now
    end

    assert_equal 3, @produk.reload.stock
    assert pesanan.reload.completed?
  end

  test "job berjalan di antrean default" do
    assert_equal "default", ExpireReturnRequestsJob.new.queue_name
  end
end
