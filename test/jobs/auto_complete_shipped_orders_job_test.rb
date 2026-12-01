require "test_helper"

class AutoCompleteShippedOrdersJobTest < ActiveJob::TestCase
  setup do
    @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)
  end

  def buat_dikirim(shipped_at:)
    buat_pesanan(user: @user, produk: @produk, status: :shipped).tap do |pesanan|
      pesanan.update!(courier: "JNE", tracking_number: "JNE123", shipped_at: shipped_at)
    end
  end

  test "pesanan yang sudah lewat batas kirim diselesaikan dan waktu selesainya tercatat" do
    lewat = buat_dikirim(shipped_at: 8.days.ago)

    AutoCompleteShippedOrdersJob.perform_now

    assert lewat.reload.completed?
    assert_in_delta Time.current, lewat.completed_at, 5.seconds
  end

  test "pesanan yang belum lewat batas tidak berubah" do
    belum = buat_dikirim(shipped_at: 6.days.ago)

    AutoCompleteShippedOrdersJob.perform_now

    assert belum.reload.shipped?
    assert_nil belum.completed_at
  end

  test "satu pesanan tidak valid tidak menghentikan pesanan lain" do
    rusak = buat_dikirim(shipped_at: 9.days.ago)
    rusak.update_columns(recipient_name: "") # membuat update! gagal
    baik  = buat_dikirim(shipped_at: 8.days.ago)

    assert_nothing_raised { AutoCompleteShippedOrdersJob.perform_now }

    assert rusak.reload.shipped?
    assert baik.reload.completed?
  end

  test "menjalankan job dua kali tidak mengubah completed_at pesanan yang sudah selesai" do
    lewat = buat_dikirim(shipped_at: 8.days.ago)
    AutoCompleteShippedOrdersJob.perform_now
    pertama = lewat.reload.completed_at

    AutoCompleteShippedOrdersJob.perform_now

    assert_equal pertama, lewat.reload.completed_at
  end

  test "pesanan yang sudah diterima pelanggan tidak disentuh job" do
    lewat = buat_dikirim(shipped_at: 8.days.ago)
    lewat.receive
    diterima = lewat.reload.completed_at

    AutoCompleteShippedOrdersJob.perform_now

    assert_equal diterima, lewat.reload.completed_at
  end

  test "job berjalan di antrean default" do
    assert_equal "default", AutoCompleteShippedOrdersJob.new.queue_name
  end
end
